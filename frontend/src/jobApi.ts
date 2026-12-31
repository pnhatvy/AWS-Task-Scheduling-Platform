import { clearAuthSession, getAccessToken } from "./auth";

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

export type UpdateJobInput = CreateJobInput & {
  version: number;
};

export type CreatedJob = CreateJobInput & {
  jobId: string;
  version: number;
  status: string;
  scheduleState: string;
};

export type JobListItem = {
  jobId: string;
  name: string;
  status: string;
  scheduleState?: string;
  scheduleExpression: string;
  httpMethod: "GET" | "POST";
  endpoint: string;
};

export type ExecutionItem = {
  executionKey: string;
  executionId?: string;
  status: string;
  httpMethod?: "GET" | "POST";
  endpoint?: string;
  scheduledAt?: string;
  startedAt?: string;
  finishedAt?: string;
  durationMs?: number;
  scheduleDelayMs?: number;
  httpStatusCode?: number;
  attemptCount?: number;
  retryCount?: number;
  errorCode?: string;
  errorMessage?: string;
};

type Paginated<T> = {
  items: T[];
  nextCursor: string | null;
};

type ApiResponse<T> = {
  success: boolean;
  data?: T;
  error?: {
    code?: string;
    message?: string;
  };
};

async function requestApi<T>(
  baseUrl: string | undefined,
  path: string,
  options: RequestInit,
  failureMessage: string,
): Promise<T>;

async function requestApi(
  baseUrl: string | undefined,
  path: string,
  options: RequestInit,
  failureMessage: string,
  expectNoContent: true,
): Promise<void>;

async function requestApi<T>(
  baseUrl: string | undefined,
  path: string,
  options: RequestInit,
  failureMessage: string,
  expectNoContent = false,
): Promise<T | void> {
  if (!baseUrl) {
    throw new Error("AWS API URL is not configured.");
  }

  const configuredUrl = new URL(baseUrl);

  if (configuredUrl.protocol !== "https:") {
    throw new Error("The authenticated AWS API URL must use HTTPS.");
  }

  const accessToken = await getAccessToken();

  const headers = new Headers(options.headers);
  headers.set("Authorization", `Bearer ${accessToken}`);

  const response = await fetch(`${baseUrl.replace(/\/+$/, "")}${path}`, {
    ...options,
    headers,
    credentials: "omit",
    redirect: "error",
  });

  if (response.status === 401) {
    await clearAuthSession();
    throw new Error("The API rejected your session. Please sign in again.");
  }

  if (expectNoContent && response.ok) {
    if (response.status !== 204) {
      throw new Error(
        `The API returned HTTP ${response.status}; expected HTTP 204.`,
      );
    }

    return;
  }

  let result: ApiResponse<T>;

  try {
    result = (await response.json()) as ApiResponse<T>;
  } catch {
    throw new Error(
      `The API returned an invalid response (HTTP ${response.status}).`,
    );
  }

  if (
    !response.ok ||
    !result.success ||
    result.data === undefined ||
    result.data === null
  ) {
    throw new Error(
      result.error?.message || `${failureMessage} (HTTP ${response.status}).`,
    );
  }

  return result.data;
}

export async function createJob(input: CreateJobInput): Promise<CreatedJob> {
  const baseUrl = import.meta.env.VITE_JOB_API_URL?.trim();

  return requestApi<CreatedJob>(
    baseUrl,
    "/api/v1/jobs",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
      },
      body: JSON.stringify(input),
    },
    "Could not create the job",
  );
}

export async function listJobs(
  signal?: AbortSignal,
  cursor?: string,
): Promise<Paginated<JobListItem>> {
  const baseUrl = import.meta.env.VITE_JOB_API_URL?.trim();

  const params = new URLSearchParams();
  if (cursor) params.set("cursor", cursor);

  const query = params.toString();
  const path = `/api/v1/jobs${query ? `?${query}` : ""}`;

  return requestApi<Paginated<JobListItem>>(
    baseUrl,
    path,
    {
      method: "GET",
      signal,
    },
    "Could not load jobs",
  );
}

export async function listExecutions(
  jobId: string,
  cursor?: string,
  signal?: AbortSignal,
): Promise<Paginated<ExecutionItem>> {
  const baseUrl =
    import.meta.env.VITE_EXECUTION_API_URL?.trim() ||
    import.meta.env.VITE_JOB_API_URL?.trim();

  const params = new URLSearchParams();
  if (cursor) params.set("cursor", cursor);

  const query = params.toString();
  const path =
    `/api/v1/jobs/${encodeURIComponent(jobId)}/executions` +
    (query ? `?${query}` : "");

  return requestApi<Paginated<ExecutionItem>>(
    baseUrl,
    path,
    {
      method: "GET",
      signal,
    },
    "Could not load executions",
  );
}
export async function getJob(jobId: string): Promise<CreatedJob> {
  const baseUrl = import.meta.env.VITE_JOB_API_URL?.trim();

  return requestApi<CreatedJob>(
    baseUrl,
    `/api/v1/jobs/${encodeURIComponent(jobId)}`,
    {
      method: "GET",
    },
    "Could not load the job",
  );
}

export async function activateJob(
  jobId: string,
  version: number,
): Promise<CreatedJob> {
  if (!Number.isSafeInteger(version) || version < 1) {
    throw new Error("A valid job version is required.");
  }

  const baseUrl = import.meta.env.VITE_JOB_API_URL?.trim();

  return requestApi<CreatedJob>(
    baseUrl,
    `/api/v1/jobs/${encodeURIComponent(jobId)}/activate`,
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ version }),
    },
    "Could not activate the job",
  );
}

export async function updateJob(
  jobId: string,
  input: UpdateJobInput,
): Promise<CreatedJob> {
  if (!Number.isSafeInteger(input.version) || input.version < 1) {
    throw new Error("A valid job version is required.");
  }

  const baseUrl = import.meta.env.VITE_JOB_API_URL?.trim();

  return requestApi<CreatedJob>(
    baseUrl,
    `/api/v1/jobs/${encodeURIComponent(jobId)}`,
    {
      method: "PATCH",
      headers: {
        "Content-Type": "application/json",
      },
      body: JSON.stringify(input),
    },
    "Could not update the job",
  );
}

export async function deleteJob(jobId: string): Promise<void> {
  const baseUrl = import.meta.env.VITE_JOB_API_URL?.trim();

  return requestApi(
    baseUrl,
    `/api/v1/jobs/${encodeURIComponent(jobId)}`,
    {
      method: "DELETE",
    },
    "Could not delete the job",
    true,
  );
}