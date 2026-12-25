use axum::extract::State;
use axum::http::StatusCode;
use axum::Json;
use chrono::{DateTime, Days, NaiveDate, TimeZone};
use chrono_tz::Tz;
use serde::{Deserialize, Serialize};
use std::sync::Arc;

use crate::db::Db;
use crate::monitor::now_ms;
use crate::security::ApiError;
use crate::{AppState, Event};

const KEY: &str = "prayer";
const MINUTE_MS: f64 = 60_000.0;

#[derive(Clone, Copy, Debug, Default, Deserialize, Serialize, PartialEq)]
#[serde(rename_all = "snake_case")]
enum Method {
    #[default]
    Kemenag,
    Mwl,
    Isna,
    UmmAlQura,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Location {
    city: Option<String>,
    latitude: f64,
    longitude: f64,
    timezone: Tz,
    #[serde(default)]
    method: Method,
    #[serde(default)]
    hanafi_asr: bool,
    #[serde(default)]
    ramadan: bool,
    #[serde(default)]
    elevation_meters: u32,
}

impl Location {
    fn validate(&self) -> Result<(), ApiError> {
        if !(-90.0..=90.0).contains(&self.latitude)
            || !(-180.0..=180.0).contains(&self.longitude)
            || self.elevation_meters > 9000
            || self.city.as_ref().is_some_and(|name| name.len() > 128)
        {
            return Err(ApiError(StatusCode::BAD_REQUEST, "invalid_prayer_location"));
        }
        Ok(())
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
enum Prayer {
    Imsak,
    Fajr,
    Sunrise,
    Dhuhr,
    Asr,
    Maghrib,
    Isha,
}

#[derive(Clone, Copy, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct Time {
    name: Prayer,
    at: i64,
    estimated: bool,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Schedule {
    location: Location,
    date: NaiveDate,
    times: Vec<Time>,
    next_prayer: Option<Time>,
    countdown_seconds: Option<i64>,
    server_now: i64,
}

fn solar_position(milliseconds: f64) -> (f64, f64) {
    // U.S. Naval Observatory, Computing Approximate Solar Coordinates.
    let days = milliseconds / 86_400_000.0 + 2_440_587.5 - 2_451_545.0;
    let anomaly = (357.529 + 0.985_600_28 * days).to_radians();
    let mean = (280.459 + 0.985_647_36 * days).rem_euclid(360.0);
    let longitude = (mean + 1.915 * anomaly.sin() + 0.020 * (2.0 * anomaly).sin()).to_radians();
    let obliquity = (23.439 - 0.000_000_36 * days).to_radians();
    let ascension = (obliquity.cos() * longitude.sin()).atan2(longitude.cos());
    let declination = (obliquity.sin() * longitude.sin()).asin();
    let equation = (mean - ascension.to_degrees() + 180.0).rem_euclid(360.0) - 180.0;
    (equation * 4.0, declination)
}

struct SolarDay {
    mean_noon: f64,
    latitude: f64,
}

impl SolarDay {
    fn new(date: NaiveDate, zone: Tz, latitude: f64, longitude: f64) -> Option<Self> {
        let noon = date.and_hms_opt(12, 0, 0)?;
        let local_noon = zone.from_local_datetime(&noon).earliest().or_else(|| {
            zone.from_local_datetime(&date.and_hms_opt(13, 0, 0)?)
                .earliest()
        })?;
        let nominal_noon = noon.and_utc().timestamp_millis() as f64 - longitude * 4.0 * MINUTE_MS;
        let days = ((local_noon.timestamp_millis() as f64 - nominal_noon) / 86_400_000.0).round();
        Some(Self {
            mean_noon: nominal_noon + days * 86_400_000.0,
            latitude: latitude.to_radians(),
        })
    }

    fn crossing(&self, altitude: impl Fn(f64) -> f64, morning: bool) -> Option<f64> {
        let mut estimate = self.mean_noon + if morning { -6.0 } else { 6.0 } * 60.0 * MINUTE_MS;
        for _ in 0..3 {
            let (equation, declination) = solar_position(estimate);
            let angle = (altitude(declination).sin() - self.latitude.sin() * declination.sin())
                / (self.latitude.cos() * declination.cos());
            if !(-1.0..=1.0).contains(&angle) {
                return None;
            }
            let minutes = angle.acos().to_degrees() * if morning { -4.0 } else { 4.0 };
            estimate = self.mean_noon + (minutes - equation) * MINUTE_MS;
        }
        Some(estimate)
    }

    fn transit(&self) -> f64 {
        let (equation, _) = solar_position(self.mean_noon);
        self.mean_noon - equation * MINUTE_MS
    }
}

fn day_times(location: &Location, date: NaiveDate) -> Option<Vec<Time>> {
    let method = location.method;
    let (fajr_angle, isha_angle): (f64, f64) = match method {
        Method::Kemenag => (20.0, 18.0),
        Method::Mwl => (18.0, 17.0),
        Method::Isna => (15.0, 15.0),
        Method::UmmAlQura => (18.5, 0.0),
    };
    let horizon = (-0.833 - 0.0347 * f64::from(location.elevation_meters).sqrt()).to_radians();
    let day_at =
        |date, latitude| SolarDay::new(date, location.timezone, latitude, location.longitude);
    let safe_latitude = location.latitude.clamp(-48.5, 48.5);
    let day = day_at(date, location.latitude)?;
    let horizon_times = |day: &SolarDay| {
        Some((
            day.crossing(|_| horizon, true)?,
            day.crossing(|_| horizon, false)?,
        ))
    };
    let (day, sunrise, sunset, estimated_day) = if let Some((rise, set)) = horizon_times(&day) {
        (day, rise, set, false)
    } else {
        let day = day_at(date, safe_latitude)?;
        let (rise, set) = horizon_times(&day)?;
        (day, rise, set, true)
    };
    let adjacent = |forward: bool| -> Option<(f64, bool)> {
        let date = if forward {
            date.checked_add_days(Days::new(1))?
        } else {
            date.checked_sub_days(Days::new(1))?
        };
        let latitude = if estimated_day {
            safe_latitude
        } else {
            location.latitude
        };
        let adjacent = day_at(date, latitude)?;
        let crossing = adjacent.crossing(|_| horizon, forward);
        crossing.map(|at| (at, estimated_day)).or_else(|| {
            day_at(date, safe_latitude)?
                .crossing(|_| horizon, forward)
                .map(|at| (at, true))
        })
    };
    let night_minutes = 6.0 * 60.0 * MINUTE_MS;
    let (last_sunset, last_estimated) = adjacent(false).unwrap_or((sunrise - night_minutes, true));
    let (next_sunrise, next_estimated) = adjacent(true).unwrap_or((sunset + night_minutes, true));
    let earliest = sunrise - (sunrise - last_sunset).max(0.0) * fajr_angle / 60.0;
    let latest = sunset + (next_sunrise - sunset).max(0.0) * isha_angle / 60.0;
    let dawn = day.crossing(|_| -fajr_angle.to_radians(), true);
    let dusk = day.crossing(|_| -isha_angle.to_radians(), false);
    let asr_ratio = if location.hanafi_asr { 2.0 } else { 1.0 };
    let asr = day.crossing(
        |dec| {
            (asr_ratio + (day.latitude - dec).abs().tan())
                .recip()
                .atan()
        },
        false,
    );
    let time = |name, at: f64, estimated| {
        let minutes = at / MINUTE_MS;
        let minute = if method == Method::Kemenag {
            match name {
                Prayer::Sunrise => minutes.floor() - 2.0,
                _ => minutes.ceil() + 2.0,
            }
        } else {
            minutes.round()
        };
        Time {
            name,
            at: (minute * MINUTE_MS) as i64,
            estimated,
        }
    };
    let use_early = dawn.is_none_or(|at| at < earliest);
    let fajr = time(
        Prayer::Fajr,
        dawn.unwrap_or(earliest).max(earliest),
        estimated_day || use_early || last_estimated,
    );
    let isha = if method == Method::UmmAlQura {
        let delay = if location.ramadan { 120.0 } else { 90.0 };
        time(Prayer::Isha, sunset + delay * MINUTE_MS, estimated_day)
    } else {
        let use_late = dusk.is_none_or(|at| at > latest);
        time(
            Prayer::Isha,
            dusk.unwrap_or(latest).min(latest),
            estimated_day || use_late || next_estimated,
        )
    };
    let mut times = Vec::with_capacity(7);
    if method == Method::Kemenag {
        times.push(Time {
            name: Prayer::Imsak,
            at: fajr.at - 10 * 60_000,
            estimated: fajr.estimated,
        });
    }
    times.extend([
        fajr,
        time(Prayer::Sunrise, sunrise, estimated_day),
        time(Prayer::Dhuhr, day.transit(), false),
        time(
            Prayer::Asr,
            asr.unwrap_or((day.transit() + sunset) / 2.0),
            estimated_day || asr.is_none(),
        ),
        time(Prayer::Maghrib, sunset, estimated_day),
        isha,
    ]);
    times.sort_by_key(|time| time.at);
    Some(times)
}

fn schedule(location: Location, now: i64) -> Schedule {
    let date = DateTime::from_timestamp_millis(now)
        .unwrap()
        .with_timezone(&location.timezone)
        .date_naive();
    let times = day_times(&location, date).unwrap_or_default();
    let next_prayer = [
        date.checked_sub_days(Days::new(1)),
        date.checked_add_days(Days::new(1)),
        date.checked_add_days(Days::new(2)),
    ]
    .into_iter()
    .flatten()
    .filter_map(|date| day_times(&location, date))
    .flatten()
    .chain(times.iter().copied())
    .filter(|time| time.at > now && !matches!(time.name, Prayer::Imsak | Prayer::Sunrise))
    .min_by_key(|time| time.at);
    let countdown_seconds = next_prayer.map(|time| (time.at - now + 999) / 1000);
    Schedule {
        location,
        date,
        times,
        next_prayer,
        countdown_seconds,
        server_now: now,
    }
}

pub type Clock = Option<(NaiveDate, Option<i64>)>;

fn publish(state: &AppState, schedule: Option<Schedule>, force: bool) {
    let current = schedule
        .as_ref()
        .map(|s| (s.date, s.next_prayer.map(|p| p.at)));
    let mut last = state.prayer_clock.lock().unwrap();
    if force || *last != current {
        *last = current;
        let _ = state.events.send(Event::Prayer(schedule));
    }
}

pub fn snapshot(state: &AppState) -> Result<Option<Schedule>, ApiError> {
    let _mutation = state.mutations.lock().unwrap();
    snapshot_locked(state)
}

pub fn snapshot_locked(state: &AppState) -> Result<Option<Schedule>, ApiError> {
    let location = state.db.read(|conn| Db::state::<Location>(conn, KEY))?;
    let current = location.map(|location| schedule(location, now_ms()));
    publish(state, current.clone(), false);
    Ok(current)
}

pub async fn get(State(state): State<Arc<AppState>>) -> Result<Json<Option<Schedule>>, ApiError> {
    Ok(Json(snapshot(&state)?))
}

pub async fn put(
    State(state): State<Arc<AppState>>,
    Json(location): Json<Option<Location>>,
) -> Result<Json<Option<Schedule>>, ApiError> {
    let _mutation = state.mutations.lock().unwrap();
    if let Some(location) = &location {
        location.validate()?;
    }
    state
        .db
        .transaction(|tx| Db::save_state(tx, KEY, &location))?;
    let current = location.map(|location| schedule(location, now_ms()));
    publish(&state, current.clone(), true);
    Ok(Json(current))
}

pub async fn preview(Json(location): Json<Location>) -> Result<Json<Schedule>, ApiError> {
    location.validate()?;
    Ok(Json(schedule(location, now_ms())))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn jakarta() -> Location {
        Location {
            city: Some("Jakarta".into()),
            latitude: -6.1667,
            longitude: 106.85,
            timezone: chrono_tz::Asia::Jakarta,
            method: Method::Kemenag,
            hanafi_asr: false,
            ramadan: false,
            elevation_meters: 50,
        }
    }

    #[test]
    fn kemenag_jakarta_tracks_worked_example() {
        let location = jakarta();
        let date = NaiveDate::from_ymd_opt(2013, 8, 17).unwrap();
        let times = day_times(&location, date).unwrap();
        for (name, hour, minute) in [(Prayer::Asr, 15, 20), (Prayer::Isha, 19, 8)] {
            let target = location
                .timezone
                .with_ymd_and_hms(2013, 8, 17, hour, minute, 0)
                .unwrap()
                .timestamp_millis();
            let actual = times.iter().find(|time| time.name == name).unwrap();
            assert!(
                (actual.at - target).abs() <= 120_000,
                "{actual:?} differs from {target}"
            );
            assert!(!actual.estimated);
        }
    }

    #[test]
    fn polar_location_has_estimates_and_valid_next_prayer() {
        let mut location = jakarta();
        location.latitude = 89.0;
        location.longitude = 18.95;
        location.timezone = chrono_tz::Arctic::Longyearbyen;
        let now = location
            .timezone
            .with_ymd_and_hms(2026, 6, 21, 23, 30, 0)
            .unwrap()
            .timestamp_millis();
        let result = schedule(location, now);
        assert!(result.times.iter().any(|time| time.estimated));
        let next = result.next_prayer.unwrap();
        assert_eq!(next.name, Prayer::Fajr);
        assert!(next.at > now);
    }

    #[test]
    fn umm_al_qura_ramadan_extends_isha_and_uses_local_date() {
        let mut location = jakarta();
        location.method = Method::UmmAlQura;
        location.timezone = chrono_tz::Pacific::Kiritimati;
        location.longitude = -157.4;
        location.latitude = 1.9;
        let now = location
            .timezone
            .with_ymd_and_hms(2026, 3, 1, 20, 45, 0)
            .unwrap()
            .timestamp_millis();
        let standard = schedule(location.clone(), now);
        location.ramadan = true;
        let ramadan = schedule(location, now);
        assert_eq!(ramadan.date.to_string(), "2026-03-01");
        let find = |s: &Schedule, name| s.times.iter().find(|time| time.name == name).unwrap().at;
        assert_eq!(
            find(&standard, Prayer::Isha) - find(&standard, Prayer::Maghrib),
            90 * 60_000
        );
        assert_eq!(
            find(&ramadan, Prayer::Isha) - find(&ramadan, Prayer::Maghrib),
            120 * 60_000
        );
        assert_eq!(standard.next_prayer.unwrap().name, Prayer::Fajr);
    }
}
