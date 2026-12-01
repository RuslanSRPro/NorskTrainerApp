// Install before importing production modules: source-request captures fetch at import time.
// Dispatch only to an explicit test stub. Unmocked network access is forbidden.
const dispatch = (...args) => {
  if (globalThis.fetch === dispatch) throw new Error('TEST_UNMOCKED_NETWORK_FORBIDDEN');
  return globalThis.fetch(...args);
};
globalThis.fetch = dispatch;
