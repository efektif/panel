use axum::extract::State;
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::Json;
use chrono::{DateTime, NaiveDate};
use chrono_tz::Tz;
use serde::{Deserialize, Serialize};
use std::sync::Arc;

use crate::db::Db;
use crate::monitor::now_ms;
use crate::security::ApiError;
use crate::{AppState, Event};

const KEY: &str = "focus";

#[derive(Clone, Copy, Debug, Default, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
enum Mode {
    #[default]
    Idle,
    Focus,
    ShortBreak,
    LongBreak,
}

impl Mode {
    fn default_seconds(self) -> u32 {
        match self {
            Self::Idle => 0,
            Self::Focus => 25 * 60,
            Self::ShortBreak => 5 * 60,
            Self::LongBreak => 15 * 60,
        }
    }
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Timer {
    revision: u64,
    mode: Mode,
    duration_seconds: u32,
    remaining_ms: i64,
    ends_at: Option<i64>,
    session_count: u64,
    sessions_today: u64,
    daily_goal: u32,
    goal_date: NaiveDate,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    #[serde(flatten)]
    timer: Timer,
    server_now: i64,
    timezone: Tz,
}

#[derive(Deserialize)]
#[serde(
    rename_all_fields = "camelCase",
    rename_all = "snake_case",
    tag = "action"
)]
enum Action {
    Start {
        mode: Option<Mode>,
        duration_seconds: Option<u32>,
    },
    Pause,
    Reset,
    Complete,
    SetGoal {
        daily_goal: u32,
    },
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Command {
    expected_revision: u64,
    #[serde(flatten)]
    action: Action,
}

impl Timer {
    fn new(now: i64, tz: Tz) -> Self {
        Self {
            revision: 0,
            mode: Mode::Idle,
            duration_seconds: 0,
            remaining_ms: 0,
            ends_at: None,
            session_count: 0,
            sessions_today: 0,
            daily_goal: 4,
            goal_date: Self::date(now, tz),
        }
    }

    fn date(now: i64, tz: Tz) -> NaiveDate {
        DateTime::from_timestamp_millis(now)
            .unwrap()
            .with_timezone(&tz)
            .date_naive()
    }

    fn roll_day(&mut self, now: i64, tz: Tz) -> bool {
        let date = Self::date(now, tz);
        if self.goal_date == date {
            return false;
        }
        self.goal_date = date;
        self.sessions_today = 0;
        true
    }

    fn finish(&mut self, now: i64, tz: Tz) {
        self.roll_day(now, tz);
        if self.mode == Mode::Focus {
            self.session_count += 1;
            self.sessions_today += 1;
        }
        self.reset();
    }

    fn reset(&mut self) {
        self.mode = Mode::Idle;
        self.ends_at = None;
        self.remaining_ms = 0;
        self.duration_seconds = 0;
    }

    fn advance(&mut self, now: i64, tz: Tz) -> bool {
        let expired = self.ends_at.filter(|end| *end <= now);
        if let Some(end) = expired {
            self.finish(end, tz);
        }
        self.roll_day(now, tz) || expired.is_some()
    }

    fn apply(&mut self, action: Action, now: i64, tz: Tz) -> Result<(), ApiError> {
        let invalid = ApiError(StatusCode::BAD_REQUEST, "invalid_focus_action");
        match action {
            Action::Start {
                mode: None,
                duration_seconds: None,
            } if self.mode != Mode::Idle && self.ends_at.is_none() => {
                self.ends_at = Some(now + self.remaining_ms);
            }
            Action::Start {
                mode: Some(mode),
                duration_seconds,
            } if mode != Mode::Idle && self.mode == Mode::Idle => {
                let duration = duration_seconds.unwrap_or_else(|| mode.default_seconds());
                if !(1..=14_400).contains(&duration) {
                    return Err(invalid);
                }
                self.mode = mode;
                self.duration_seconds = duration;
                self.remaining_ms = i64::from(duration) * 1000;
                self.ends_at = Some(now + self.remaining_ms);
            }
            Action::Pause if self.ends_at.is_some() => {
                self.remaining_ms = self.ends_at.take().unwrap() - now;
            }
            Action::Reset => self.reset(),
            Action::Complete if self.mode != Mode::Idle => self.finish(now, tz),
            Action::SetGoal { daily_goal } if (1..=100).contains(&daily_goal) => {
                self.daily_goal = daily_goal;
            }
            _ => return Err(invalid),
        }
        Ok(())
    }

    fn snapshot(mut self, now: i64, timezone: Tz) -> Snapshot {
        if let Some(end) = self.ends_at {
            self.remaining_ms = (end - now).clamp(0, i64::from(self.duration_seconds) * 1000);
        }
        Snapshot {
            timer: self,
            server_now: now,
            timezone,
        }
    }
}

enum Outcome {
    Applied,
    Conflict,
    Invalid(ApiError),
}

fn update(
    state: &AppState,
    command: Option<Command>,
    now: i64,
) -> Result<(Snapshot, Outcome), ApiError> {
    let tz = state.config.focus_timezone;
    let (snapshot, outcome, changed) = state.db.transaction(|tx| {
        let stored: Option<Timer> = Db::state(tx, KEY)?;
        let initial = stored.is_none();
        let mut timer = stored.unwrap_or_else(|| Timer::new(now, tz));
        let mut changed = timer.advance(now, tz);
        if changed {
            timer.revision += 1;
        }
        let outcome = match command {
            Some(cmd) if cmd.expected_revision != timer.revision => Outcome::Conflict,
            Some(cmd) => match timer.apply(cmd.action, now, tz) {
                Ok(()) => {
                    timer.revision += 1;
                    changed = true;
                    Outcome::Applied
                }
                Err(error) => Outcome::Invalid(error),
            },
            None => Outcome::Applied,
        };
        if changed || initial {
            Db::save_state(tx, KEY, &timer)?;
        }
        Ok((timer.snapshot(now, tz), outcome, changed))
    })?;
    if changed {
        let _ = state.events.send(Event::Focus(snapshot.clone()));
    }
    Ok((snapshot, outcome))
}

pub fn snapshot(state: &AppState) -> Result<Snapshot, ApiError> {
    let _mutation = state.mutations.lock().unwrap();
    snapshot_locked(state)
}

pub fn snapshot_locked(state: &AppState) -> Result<Snapshot, ApiError> {
    update(state, None, now_ms()).map(|(snapshot, _)| snapshot)
}

pub async fn get(State(state): State<Arc<AppState>>) -> Result<Json<Snapshot>, ApiError> {
    Ok(Json(snapshot(&state)?))
}

pub async fn command(
    State(state): State<Arc<AppState>>,
    Json(command): Json<Command>,
) -> Result<Response, ApiError> {
    let _mutation = state.mutations.lock().unwrap();
    let (snapshot, outcome) = update(&state, Some(command), now_ms())?;
    match outcome {
        Outcome::Applied => Ok(Json(snapshot).into_response()),
        Outcome::Conflict => Ok((StatusCode::CONFLICT, Json(snapshot)).into_response()),
        Outcome::Invalid(error) => Err(error),
    }
}
