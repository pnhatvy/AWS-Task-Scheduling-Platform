export const ACTIVATION_RECOVERY_MAX_INVOCATION_MS = 60_000;

function readInteger(env, name, fallback, minimum, maximum) {
  const raw = env[name];

  if (raw === undefined) {
    return fallback;
  }

  if (typeof raw !== "string" || !/^[1-9]\d*$/.test(raw)) {
    throw new Error(`Invalid environment variable: ${name}`);
  }

  const value = Number(raw);

  if (!Number.isSafeInteger(value) || value < minimum || value > maximum) {
    throw new Error(`Invalid environment variable: ${name}`);
  }

  return value;
}

export function loadActivationRecoveryConfig(env = process.env) {
  const flag = env.ENABLE_ACTIVATION_RECOVERY;

  if (flag !== undefined && flag !== "true" && flag !== "false") {
    throw new Error("Invalid environment variable: ENABLE_ACTIVATION_RECOVERY");
  }

  const config = {
    enabled: flag === "true",
    staleAfterMs: readInteger(
      env,
      "ACTIVATION_RECOVERY_STALE_AFTER_MS",
      300_000,
      60_000,
      86_400_000,
    ),
    leaseMs: readInteger(env, "ACTIVATION_RECOVERY_LEASE_MS", 120_000, 60_001, 900_000),
    minimumRemainingMs: readInteger(
      env,
      "ACTIVATION_RECOVERY_MIN_REMAINING_MS",
      10_000,
      1_000,
      30_000,
    ),
    runBudgetMs: readInteger(env, "ACTIVATION_RECOVERY_RUN_BUDGET_MS", 50_000, 1_000, 59_000),
    maxJobs: readInteger(env, "ACTIVATION_RECOVERY_MAX_JOBS", 10, 1, 100),
    maxEvaluatedItems: readInteger(env, "ACTIVATION_RECOVERY_MAX_EVALUATED_ITEMS", 100, 1, 10_000),
    pageSize: readInteger(env, "ACTIVATION_RECOVERY_PAGE_SIZE", 10, 1, 100),
    maxPages: readInteger(env, "ACTIVATION_RECOVERY_MAX_PAGES", 20, 1, 1_000),
  };

  if (
    config.staleAfterMs < config.leaseMs ||
    config.runBudgetMs <= config.minimumRemainingMs ||
    config.runBudgetMs + config.minimumRemainingMs > ACTIVATION_RECOVERY_MAX_INVOCATION_MS
  ) {
    throw new Error("Invalid activation recovery timing configuration");
  }

  return Object.freeze(config);
}
