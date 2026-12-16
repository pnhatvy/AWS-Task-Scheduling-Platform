export async function recoverFinalizedJob({
  repository,
  jobId,
  expectedVersion,
  expectedStatus,
  expectedScheduleState,
  expectedScheduleArn,
  operation,
  originalError,
}) {
  try {
    const current = await repository.findById(jobId);

    const matches =
      current &&
      current.version === expectedVersion &&
      current.status === expectedStatus &&
      current.scheduleState === expectedScheduleState &&
      current.scheduleArn === expectedScheduleArn;

    if (matches) {
      return current;
    }
  } catch {
    console.error("Failed to verify job finalization", {
      jobId,
      operation,
    });
  }

  console.error("Job finalization requires reconciliation", {
    jobId,
    operation,
  });

  throw originalError;
}
