export type CreateJobInput = {
  name: string;
  description?: string;
  endpoint: string;
  httpMethod: "GET" | "POST";
  requestBody?: Record<string, unknown>;
  scheduleExpression: string;
  timezone: string;
  timeoutMs: number;
  retryPolicy: {
    maxRetries: number;
    baseDelayMs: number;
  };
};

export type CreatedJob = CreateJobInput & {
  jobId: string;
  version: number;
  status: string;
  scheduleState: string;
};

type CreateJobResponse = {
  success: boolean;
  data?: CreatedJob;
  error?: {
    code?: string;
    message?: string;
  };
};

export async function createJob(input: CreateJobInput): Promise<CreatedJob> {
  const baseUrl = import.meta.env.VITE_JOB_API_URL?.trim();

  if (!baseUrl) {
    throw new Error("Job API URL is not configured.");
  }

  const response = await fetch(
    `${baseUrl.replace(/\/+$/, "")}/api/v1/jobs`,
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
      },
      body: JSON.stringify(input),
    },
  );

  let result: CreateJobResponse;

  try {
    result = (await response.json()) as CreateJobResponse;
  } catch {
    throw new Error("The Job API returned an invalid response.");
  }

  if (!response.ok || !result.success || !result.data) {
    throw new Error(result.error?.message || "Could not create the job.");
  }

  return result.data;
}

export type JobListItem = {
  jobId: string;
  name: string;
  status: string;
  scheduleState?: string;
  scheduleExpression: string;
  httpMethod: "GET" | "POST";
  endpoint: string;
};

type ListJobsResponse = {
  success: boolean;
  data?: {
    items: JobListItem[];
    nextCursor: string | null;
  };
  error?: {
    message?: string;
  };
};

export async function listJobs(
  signal?: AbortSignal,
  cursor?: string,
): Promise<{ items: JobListItem[]; nextCursor: string | null }> {
  const baseUrl = import.meta.env.VITE_JOB_API_URL?.trim();

  if (!baseUrl) {
    throw new Error("Job API URL is not configured.");
  }

  const params = new URLSearchParams();
  if (cursor) params.set("cursor", cursor);
  const suffix = params.toString();
  const response = await fetch(`${baseUrl.replace(/\/+$/, "")}/api/v1/jobs${suffix ? `?${suffix}` : ""}`, { signal });

  let result: ListJobsResponse;

  try {
    result = (await response.json()) as ListJobsResponse;
  } catch {
    throw new Error("The Job API returned an invalid response.");
  }

  if (!response.ok || !result.success || !result.data) {
    throw new Error(result.error?.message || "Could not load jobs.");
  }

  return result.data;
}

export type ExecutionItem = {
  executionKey: string; status: string; scheduledAt?: string;
  httpStatusCode?: number; attemptCount?: number; errorMessage?: string;
};

export async function listExecutions(jobId: string, cursor?: string, signal?: AbortSignal): Promise<{ items: ExecutionItem[]; nextCursor: string | null }> {
  const baseUrl = import.meta.env.VITE_EXECUTION_API_URL?.trim() || import.meta.env.VITE_JOB_API_URL?.trim();
  if (!baseUrl) throw new Error("Execution API URL is not configured.");
  const params = new URLSearchParams();
  if (cursor) params.set("cursor", cursor);
  const suffix = params.toString();
  const response = await fetch(`${baseUrl.replace(/\/+$/, "")}/api/v1/jobs/${encodeURIComponent(jobId)}/executions${suffix ? `?${suffix}` : ""}`, { signal });
  let result: { success: boolean; data?: { items: ExecutionItem[]; nextCursor: string | null }; error?: { message?: string } };
  try { result = await response.json(); } catch { throw new Error("The Execution API returned an invalid response."); }
  if (!response.ok || !result.success || !result.data) throw new Error(result.error?.message || "Could not load executions.");
  return result.data;
}
