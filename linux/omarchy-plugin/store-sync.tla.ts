// Model of Store.qml sync/dirty/merge state machine (bounded to 1 record, versions 0..2).
// Traceable to linux/omarchy-plugin/Store.qml: saveRecord, syncNow, pull, mergeRecord.

export let localVer = 0;
export let serverVer = 0;
export let localDirty = false;
export let recordDirtyFlag = false;
export let pushInFlight = false;
export let pushSentVer = 0;

// Store.qml: saveRecord()
export function saveLocal() {
  if (localVer >= 2) return;
  localVer = localVer + 1;
  localDirty = true;
  recordDirtyFlag = true;
}

// Store.qml: syncNow() — sends POST /api/sync/push with snapshotted version
export function startPush() {
  if (pushInFlight || !localDirty) return;
  pushInFlight = true;
  pushSentVer = localVer;
}

// Store.qml: syncNow() callback (fixed: only clear dirty/_dirty if no newer local edit arrived)
export function finishPush() {
  if (!pushInFlight) return;
  if (pushSentVer > serverVer) {
    serverVer = pushSentVer;
  }
  if (localVer === pushSentVer) {
    localDirty = false;
    recordDirtyFlag = false;
  }
  pushInFlight = false;
}

// Another device (e.g., macOS) updates the record on the server
export function remoteEdit() {
  if (serverVer >= 2) return;
  serverVer = serverVer + 1;
}

// Store.qml: pull() -> mergeRecord()
export function pull() {
  if (serverVer <= localVer) return;
  if (recordDirtyFlag) return;
  localVer = serverVer;
}

// Safety: if no push is in flight and dirty is cleared, the server must have our local version.
export const noLostLocalEdit = () =>
  pushInFlight || localDirty || serverVer >= localVer;

// Safety: record._dirty must stay in sync with store.dirty so clean records accept remote pulls.
export const dirtyFlagMatchesDirtyMap = () => recordDirtyFlag === localDirty;
