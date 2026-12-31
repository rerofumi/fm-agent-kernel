/// Compile-time product version injected via `-DFM_AGENT_OS_VERSION=<version>`.
///
/// Release builds pass the Git tag (without the leading `v`, e.g. `0.2.3`) and
/// local `mise run build` builds auto-derive `<latest-tag>-dev.<short-commit>`
/// from Jujutsu (`jj`). Direct `dart run` invocations fall back to `'dev'`.
const String fmAgentOsVersion = String.fromEnvironment(
  'FM_AGENT_OS_VERSION',
  defaultValue: 'dev',
);
