import { useEffect, useRef, useState } from "react";
import type { FormEvent } from "react";
import { CalendarClock, ListTodo } from "lucide-react";
import JobActivationActions from "./JobActivationActions";
import JobDeleteActions from "./JobDeleteActions";

import { createJob, getJob, listJobs, updateJob } from "./jobApi";
import type { CreatedJob, CreateJobInput, JobListItem } from "./jobApi";

function parseRequestBody(value: string): Record<string, unknown> {
  let parsed: unknown;

  try {
    parsed = JSON.parse(value);
  } catch {
    throw new Error("Enter valid JSON.");
  }

  if (parsed === null || Array.isArray(parsed) || typeof parsed !== "object") {
    throw new Error("Request body must be a JSON object.");
  }

  const bodySize = new TextEncoder().encode(JSON.stringify(parsed)).length;

  if (bodySize > 16 * 1024) {
    throw new Error("Request body must not exceed 16 KiB.");
  }

  return parsed as Record<string, unknown>;
}

type JobsPageProps = {
  onViewHistory: (jobId: string) => void;
};

export default function JobsPage({ onViewHistory }: JobsPageProps) {
  const formActionInFlight = useRef(false);

  const [showForm, setShowForm] = useState(false);
  const [editingJob, setEditingJob] = useState<CreatedJob | null>(null);
  const [loadingEditJobId, setLoadingEditJobId] = useState<string | null>(null);
  const [deletingJobId, setDeletingJobId] = useState<string | null>(null);
  const [listActionError, setListActionError] = useState("");
  const [listActionMessage, setListActionMessage] = useState("");

  const [method, setMethod] = useState<"GET" | "POST">("GET");
  const [requestBody, setRequestBody] = useState("");
  const [bodyError, setBodyError] = useState("");
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [submitMessage, setSubmitMessage] = useState("");
  const [editNeedsReload, setEditNeedsReload] = useState(false);

  const [jobs, setJobs] = useState<JobListItem[]>([]);
  const [jobsLoading, setJobsLoading] = useState(true);
  const [jobsError, setJobsError] = useState("");
  const [nextCursor, setNextCursor] = useState<string | null>(null);
  const [loadingMore, setLoadingMore] = useState(false);
  const [loadMoreError, setLoadMoreError] = useState("");
  const [jobsRefresh, setJobsRefresh] = useState(0);

  const apiConfigured = Boolean(import.meta.env.VITE_JOB_API_URL?.trim());

  const listBusy =
    loadingEditJobId !== null || deletingJobId !== null || loadingMore;

  function handleCreate() {
    if (formActionInFlight.current || listBusy) return;

    setEditingJob(null);
    setMethod("GET");
    setRequestBody("");
    setBodyError("");
    setSubmitMessage("");
    setListActionError("");
    setListActionMessage("");
    setEditNeedsReload(false);
    setShowForm(true);
  }

  function handleCancel() {
    if (formActionInFlight.current) return;

    setShowForm(false);
    setEditingJob(null);
    setBodyError("");
    setSubmitMessage("");
    setEditNeedsReload(false);
  }

  async function handleEdit(jobId: string) {
    if (!apiConfigured || formActionInFlight.current || listBusy) {
      return;
    }

    formActionInFlight.current = true;
    setLoadingEditJobId(jobId);
    setListActionError("");
    setListActionMessage("");

    try {
      const job = await getJob(jobId);

      if (job.status !== "ACTIVE" || job.scheduleState !== "DISABLED") {
        throw new Error(
          "Only active jobs with a disabled schedule can be edited.",
        );
      }

      setEditingJob(job);
      setMethod(job.httpMethod);
      setRequestBody(
        job.requestBody === undefined
          ? ""
          : JSON.stringify(job.requestBody, null, 2),
      );
      setBodyError("");
      setSubmitMessage("");
      setEditNeedsReload(false);
      setShowForm(true);
    } catch (error) {
      setListActionError(
        error instanceof Error ? error.message : "Could not load the job.",
      );
    } finally {
      formActionInFlight.current = false;
      setLoadingEditJobId(null);
    }
  }

  function validateRequestBody(value: string) {
    if (!value.trim()) {
      setBodyError("");
      return;
    }

    try {
      parseRequestBody(value);
      setBodyError("");
    } catch (error) {
      setBodyError(
        error instanceof Error ? error.message : "Enter valid JSON.",
      );
    }
  }

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();

    if (!apiConfigured || formActionInFlight.current || editNeedsReload) {
      return;
    }

    setSubmitMessage("");

    let parsedBody: Record<string, unknown> | undefined;

    if (method === "POST") {
      if (editingJob?.requestBody !== undefined && !requestBody.trim()) {
        setBodyError(
          "Enter a JSON object. Use {} to replace the existing request body with an empty object.",
        );
        return;
      }

      if (requestBody.trim()) {
        try {
          parsedBody = parseRequestBody(requestBody);
        } catch (error) {
          setBodyError(
            error instanceof Error ? error.message : "Enter valid JSON.",
          );
          return;
        }
      }
    }

    setBodyError("");

    const formData = new FormData(event.currentTarget);
    const description = String(formData.get("description") ?? "").trim();

    const input: CreateJobInput = {
      name: String(formData.get("name") ?? "").trim(),
      ...(editingJob || description ? { description } : {}),
      endpoint: String(formData.get("endpoint") ?? "").trim(),
      httpMethod: method,
      ...(parsedBody !== undefined ? { requestBody: parsedBody } : {}),
      scheduleExpression: String(
        formData.get("scheduleExpression") ?? "",
      ).trim(),
      timezone: String(formData.get("timezone") ?? "").trim(),
      timeoutMs: Number(formData.get("timeoutMs")),
      retryPolicy: {
        maxRetries: Number(formData.get("maxRetries")),
        baseDelayMs: Number(formData.get("baseDelayMs")),
      },
    };

    formActionInFlight.current = true;
    setIsSubmitting(true);

    try {
      const job = editingJob
        ? await updateJob(editingJob.jobId, {
            ...input,
            version: editingJob.version,
          })
        : await createJob(input);

      if (editingJob) {
        setEditingJob(job);
        setMethod(job.httpMethod);
        setRequestBody(
          job.requestBody === undefined
            ? ""
            : JSON.stringify(job.requestBody, null, 2),
        );
      }

      setJobsLoading(true);
      setJobsRefresh((current) => current + 1);

      setSubmitMessage(
        `Job ${editingJob ? "updated" : "created"}: ${job.jobId}. ` +
          `Schedule state: ${job.scheduleState}. Version: ${job.version}.`,
      );
    } catch (error) {
      const message =
        error instanceof Error ? error.message : "Could not save the job.";

      if (editingJob) {
        setEditNeedsReload(true);
      }

      setSubmitMessage(
        editingJob
          ? `${message} Cancel and reopen Edit to load the current job before trying again.`
          : message,
      );
    } finally {
      formActionInFlight.current = false;
      setIsSubmitting(false);
    }
  }

  useEffect(() => {
    if (!apiConfigured) return;

    const controller = new AbortController();

    async function loadJobs() {
      try {
        const result = await listJobs(controller.signal);

        if (!controller.signal.aborted) {
          setJobs(result.items);
          setNextCursor(result.nextCursor);
          setLoadMoreError("");
          setJobsError("");
        }
      } catch (error) {
        if (!controller.signal.aborted) {
          setJobsError(
            error instanceof Error ? error.message : "Could not load jobs.",
          );
        }
      } finally {
        if (!controller.signal.aborted) {
          setJobsLoading(false);
        }
      }
    }

    void loadJobs();

    return () => controller.abort();
  }, [apiConfigured, jobsRefresh]);

  async function handleLoadMore() {
    if (!nextCursor || listBusy) return;

    setLoadingMore(true);
    setLoadMoreError("");

    try {
      const result = await listJobs(undefined, nextCursor);

      setJobs((current) => [...current, ...result.items]);
      setNextCursor(result.nextCursor);
    } catch (error) {
      setLoadMoreError(
        error instanceof Error ? error.message : "Could not load more jobs.",
      );
    } finally {
      setLoadingMore(false);
    }
  }

  if (showForm) {
    return (
      <section className="panel job-form-panel">
        <div className="panel-header">
          <h2>{editingJob ? "Edit job" : "Create job"}</h2>

          {editingJob && (
            <p style={{ overflowWrap: "anywhere" }}>
              Job ID: {editingJob.jobId} · Version: {editingJob.version}
            </p>
          )}

          <p>Configure a scheduled HTTP request.</p>
        </div>

        <form
          key={
            editingJob ? `${editingJob.jobId}:${editingJob.version}` : "create"
          }
          className="job-form"
          onSubmit={handleSubmit}
        >
          {!apiConfigured && (
            <div className="job-form-notice" role="status">
              Configure the Job API URL to manage jobs.
            </div>
          )}

          {submitMessage && (
            <div className="job-form-notice" role="status">
              {submitMessage}
            </div>
          )}

          <fieldset disabled={isSubmitting || editNeedsReload}>
            <legend>General information</legend>

            <label>
              Job name
              <input
                name="name"
                type="text"
                placeholder="Daily report"
                defaultValue={editingJob?.name ?? ""}
                maxLength={100}
                required
              />
            </label>

            <label>
              Description <span className="optional">Optional</span>
              <textarea
                name="description"
                rows={3}
                maxLength={500}
                placeholder="What does this job do?"
                defaultValue={editingJob?.description ?? ""}
              />
            </label>
          </fieldset>

          <fieldset disabled={isSubmitting || editNeedsReload}>
            <legend>HTTP configuration</legend>

            <label>
              Endpoint
              <input
                name="endpoint"
                type="url"
                placeholder="https://your-team-endpoint.example/health"
                defaultValue={editingJob?.endpoint ?? ""}
                required
              />
              <small>Use only an endpoint owned by your team.</small>
            </label>

            <label>
              HTTP method
              <select
                name="httpMethod"
                value={method}
                onChange={(event) => {
                  setMethod(event.target.value as "GET" | "POST");
                  setBodyError("");
                }}
              >
                <option value="GET">GET</option>
                <option value="POST">POST</option>
              </select>
            </label>

            {method === "POST" && (
              <label>
                Request body{" "}
                <span className="optional">Optional JSON object</span>
                <textarea
                  name="requestBody"
                  rows={5}
                  placeholder={'{\n  "message": "Hello"\n}'}
                  value={requestBody}
                  onChange={(event) => {
                    setRequestBody(event.target.value);

                    if (bodyError) {
                      validateRequestBody(event.target.value);
                    }
                  }}
                  onBlur={() => validateRequestBody(requestBody)}
                  aria-invalid={Boolean(bodyError)}
                  aria-describedby="request-body-help"
                />
                <small
                  id="request-body-help"
                  role={bodyError ? "alert" : undefined}
                >
                  {bodyError || "Enter a JSON object. Maximum size: 16 KiB."}
                </small>
              </label>
            )}
          </fieldset>

          <fieldset disabled={isSubmitting || editNeedsReload}>
            <legend>Schedule</legend>

            <label>
              Schedule expression
              <input
                name="scheduleExpression"
                type="text"
                placeholder="rate(5 minutes)"
                defaultValue={editingJob?.scheduleExpression ?? ""}
                required
              />
              <small>Examples: rate(5 minutes) or cron(0 9 * * ? *).</small>
            </label>

            <label>
              Timezone
              <input
                name="timezone"
                type="text"
                defaultValue={editingJob?.timezone ?? "Asia/Ho_Chi_Minh"}
                required
              />
            </label>
          </fieldset>

          <fieldset disabled={isSubmitting || editNeedsReload}>
            <legend>Execution settings</legend>

            <div className="form-grid">
              <label>
                Maximum retries
                <input
                  name="maxRetries"
                  type="number"
                  min={0}
                  max={2}
                  defaultValue={editingJob?.retryPolicy.maxRetries ?? 2}
                  required
                />
                <small>Retry behavior depends on the HTTP method.</small>
              </label>

              <label>
                Base delay (ms)
                <input
                  name="baseDelayMs"
                  type="number"
                  min={500}
                  max={2000}
                  defaultValue={editingJob?.retryPolicy.baseDelayMs ?? 1000}
                  required
                />
              </label>

              <label>
                Timeout (ms)
                <input
                  name="timeoutMs"
                  type="number"
                  min={1000}
                  max={10000}
                  defaultValue={editingJob?.timeoutMs ?? 5000}
                  required
                />
              </label>
            </div>
          </fieldset>

          <div className="form-actions">
            <button
              type="button"
              className="secondary-button"
              disabled={isSubmitting}
              onClick={handleCancel}
            >
              Cancel
            </button>

            <button
              type="submit"
              className="primary-button"
              disabled={!apiConfigured || isSubmitting || editNeedsReload}
            >
              {isSubmitting
                ? "Saving..."
                : editingJob
                  ? "Save changes"
                  : "Create job"}
            </button>
          </div>
        </form>
      </section>
    );
  }

  return (
    <section className="jobs-content">
      <div className="jobs-toolbar">
        <div>
          <h2>Scheduled jobs</h2>
          <p>View and manage your scheduled HTTP requests.</p>
        </div>

        <button
          type="button"
          className="primary-button"
          onClick={handleCreate}
          disabled={listBusy}
        >
          Create job
        </button>
      </div>

      {!apiConfigured && (
        <div className="jobs-notice">
          <CalendarClock size={18} />
          <span>Configure the Job API URL to manage scheduled jobs.</span>
        </div>
      )}

      {listActionMessage && (
        <div className="jobs-notice" role="status">
          {listActionMessage}
        </div>
      )}

      {listActionError && (
        <div className="jobs-notice" role="alert">
          {listActionError}
        </div>
      )}

      <section className="panel jobs-panel" aria-labelledby="jobs-list-title">
        <div className="panel-header">
          <h2 id="jobs-list-title">Job list</h2>
          <p>Your scheduled jobs will appear here.</p>
        </div>

        {!apiConfigured ? (
          <div className="empty-state">
            <span className="empty-icon">
              <ListTodo size={23} />
            </span>
            <h3>Job API is not configured</h3>
            <p>Configure the API to view jobs.</p>
          </div>
        ) : jobsLoading ? (
          <div className="empty-state" role="status">
            Loading jobs...
          </div>
        ) : jobsError ? (
          <div className="empty-state" role="alert">
            <h3>Could not load jobs</h3>
            <p>{jobsError}</p>

            <button
              type="button"
              className="secondary-button"
              onClick={() => {
                setJobsLoading(true);
                setJobsRefresh((current) => current + 1);
              }}
            >
              Try again
            </button>
          </div>
        ) : jobs.length === 0 ? (
          <div className="empty-state">
            <span className="empty-icon">
              <ListTodo size={23} />
            </span>
            <h3>No jobs to display</h3>
            <p>Create a job to see it here.</p>
          </div>
        ) : (
          <div>
            {jobs.map((job) => (
              <article className="panel-header" key={job.jobId}>
                <div>
                  <h3>{job.name}</h3>

                  <p>
                    {job.httpMethod} · {job.scheduleExpression}
                  </p>

                  <p>{job.endpoint}</p>

                  <p style={{ overflowWrap: "anywhere" }}>
                    Job ID: {job.jobId}
                  </p>

                  <button
                    type="button"
                    className="secondary-button job-history-button"
                    disabled={listBusy}
                    onClick={() => onViewHistory(job.jobId)}
                  >
                    View history
                  </button>

                  <button
                    type="button"
                    className="secondary-button"
                    disabled={
                      listBusy ||
                      job.status !== "ACTIVE" ||
                      job.scheduleState !== "DISABLED"
                    }
                    onClick={() => void handleEdit(job.jobId)}
                  >
                    {loadingEditJobId === job.jobId ? "Loading..." : "Edit"}
                  </button>

                  <fieldset
                    disabled={listBusy}
                    style={{ border: 0, padding: 0, margin: 0 }}
                  >
                    <JobActivationActions
                      job={job}
                      onUpdated={() => {
                        setJobsRefresh((current) => current + 1);
                      }}
                    />
                  </fieldset>

                  <JobDeleteActions
                    job={job}
                    disabled={listBusy}
                    onBusyChange={(busy) => {
                      setDeletingJobId(busy ? job.jobId : null);

                      if (busy) {
                        setListActionError("");
                        setListActionMessage("");
                      }
                    }}
                    onDeleted={(deletedJob) => {
                      setListActionError("");
                      setListActionMessage(
                        `Job deleted: ${deletedJob.name} (${deletedJob.jobId}).`,
                      );
                      setJobsLoading(true);
                      setJobsRefresh((current) => current + 1);
                    }}
                  />
                </div>

                <span>
                  Job: {job.status} · Schedule: {job.scheduleState ?? "UNKNOWN"}
                </span>
              </article>
            ))}

            {loadMoreError && <p role="alert">{loadMoreError}</p>}

            {nextCursor && (
              <button
                type="button"
                className="secondary-button"
                onClick={handleLoadMore}
                disabled={listBusy}
              >
                {loadingMore ? "Loading..." : "Load more"}
              </button>
            )}
          </div>
        )}
      </section>
    </section>
  );
}
