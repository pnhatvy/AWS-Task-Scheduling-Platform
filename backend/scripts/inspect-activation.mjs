import { JobService } from "../shared/services/job.service.mjs";

async function main() {
  const jobId = process.argv[2];

  if (!jobId) {
    console.error("Usage: node scripts/inspect-activation.mjs <jobId>");
    process.exitCode = 1;
    return;
  }

  try {
    const service = new JobService();
    const result = await service.inspectActivation(jobId);

    console.log(JSON.stringify(result, null, 2));
  } catch (error) {
    console.error(
      JSON.stringify(
        {
          message: "Could not inspect job activation",
          code: error.code ?? "INTERNAL_ERROR",
        },
        null,
        2,
      ),
    );

    process.exitCode = 1;
  }
}

await main();
