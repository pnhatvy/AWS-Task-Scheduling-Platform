import { useEffect, useState } from "react";
import type { FormEvent } from "react";
import { CalendarClock, ListTodo } from "lucide-react";
import JobActivationActions from "./JobActivationActions";

import { createJob, listJobs } from "./jobApi";
import type { CreateJobInput, JobListItem } from "./jobApi";

export default function JobsPage() {
  const [showForm, setShowForm] = useState(false);
  const [method, setMethod] = useState<"GET" | "POST">("GET");
  const [requestBody, setRequestBody] = useState("");
  const [bodyError, setBodyError] = useState("");
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [submitMessage, setSubmitMessage] = useState("");

  const [jobs, setJobs] = useState<JobListItem[]>([]);
  const [jobsLoading, setJobsLoading] = useState(true);
  const [jobsError, setJobsError] = useState("");
  const [nextCursor, setNextCursor] = useState<string | null>(null);
  const [loadingMore, setLoadingMore] = useState(false);
  const [loadMoreError, setLoadMoreError] = useState("");
  const [jobsRefresh, setJobsRefresh] = useState(0);

  const apiConfigured = Boolean(import.meta.env.VITE_JOB_API_URL?.trim());

  function validateRequestBody(value: string) {
    if (!value.trim()) {
      setBodyError("");
      return;
    }

    try {
      const parsed: unknown = JSON.parse(value);

      if (
        parsed === null ||
        Array.isArray(parsed) ||
        typeof parsed !== "object"
      ) {
        setBodyError("Request body must be a JSON object.");
        return;
      }

      const bodySize = new TextEncoder().encode(JSON.stringify(parsed)).length;

      if (bodySize > 16 * 1024) {
        setBodyError("Request body must not exceed 16 KiB.");
        return;
      }

      setBodyError("");
    } catch {
      setBodyError("Enter valid JSON.");
    }
  }

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();

    if (!apiConfigured || isSubmitting) {
      return;
    }

    setSubmitMessage("");

    let parsedBody: Record<string, unknown> | undefined;

    if (method === "POST" && requestBody.trim()) {
      try {
        const parsed: unknown = JSON.parse(requestBody);

        if (
          parsed === null ||
          Array.isArray(parsed) ||
          typeof parsed !== "object"
        ) {
          setBodyError("Request body must be a JSON object.");
          return;
        }

        const bodySize = new TextEncoder().encode(
          JSON.stringify(parsed),
        ).length;

        if (bodySize > 16 * 1024) {
          setBodyError("Request body must not exceed 16 KiB.");
          return;
        }

        parsedBody = parsed as Record<string, unknown>;
        setBodyError("");
      } catch {
        setBodyError("Enter valid JSON.");
        return;
      }
    }

    const formData = new FormData(event.currentTarget);
    const description = String(formData.get("description") ?? "").trim();

    const input: CreateJobInput = {
      name: String(formData.get("name") ?? "").trim(),
      ...(description ? { description } : {}),
      endpoint: String(formData.get("endpoint") ?? "").trim(),
      httpMethod: method,
      ...(parsedBody ? { requestBody: parsedBody } : {}),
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

    setIsSubmitting(true);

    try {
      const job = await createJob(input);

      setJobsLoading(true);
      setJobsRefresh((current) => current + 1);

      setSubmitMessage(
        `Job created: ${job.jobId}. Schedule state: ${job.scheduleState}.`,
      );
    } catch (error) {
      setSubmitMessage(
        error instanceof Error ? error.message : "Could not create the job.",
      );
    } finally {
      setIsSubmitting(false);
    }
  }

  useEffect(() => {
    if (!apiConfigured) {
      return;
    }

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
    if (!nextCursor || loadingMore) return;
    setLoadingMore(true);
    setLoadMoreError("");
    try {
      const result = await listJobs(undefined, nextCursor);
      setJobs((current) => [...current, ...result.items]);
      setNextCursor(result.nextCursor);
    } catch (error) {
      setLoadMoreError(error instanceof Error ? error.message : "Could not load more jobs.");
    } finally {
      setLoadingMore(false);
    }
  }

  if (showForm) {
    return (
      <section className="panel job-form-panel">
        <div className="panel-header">
          <h2>Create job</h2>
          <p>Configure a scheduled HTTP request.</p>
        </div>

        <form className="job-form" onSubmit={handleSubmit}>
          {!apiConfigured && (
            <div className="job-form-notice" role="status">
              Configure the Job API URL to enable job creation.
            </div>
          )}

          {submitMessage && (
            <div className="job-form-notice" role="status">
              {submitMessage}
            </div>
          )}

          <fieldset>
            <legend>General information</legend>

            <label>
              Job name
              <input
                name="name"
                type="text"
                placeholder="Daily report"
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
              />
            </label>
          </fieldset>

          <fieldset>
            <legend>HTTP configuration</legend>

            <label>
              Endpoint
              <input
                name="endpoint"
                type="url"
                placeholder="https://your-team-endpoint.example/health"
                required
              />
              <small>Use only an endpoint owned by your team.</small>
            </label>

            <label>
              HTTP method
              <select
                name="httpMethod"
                value={method}
                onChange={(event) =>
                  setMethod(event.target.value as "GET" | "POST")
                }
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

          <fieldset>
            <legend>Schedule</legend>

            <label>
              Schedule expression
              <input
                name="scheduleExpression"
                type="text"
                placeholder="rate(5 minutes)"
                required
              />
              <small>Examples: rate(5 minutes) or cron(0 9 * * ? *).</small>
            </label>

            <label>
              Timezone
              <input
                name="timezone"
                type="text"
                defaultValue="Asia/Ho_Chi_Minh"
                required
              />
            </label>
          </fieldset>

          <fieldset>
            <legend>Execution settings</legend>

            <div className="form-grid">
              <label>
                Maximum retries
                <input
                  name="maxRetries"
                  type="number"
                  min={0}
                  max={2}
                  defaultValue={2}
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
                  defaultValue={1000}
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
                  defaultValue={5000}
                  required
                />
              </label>
            </div>
          </fieldset>

          <div className="form-actions">
            <button
              type="button"
              className="secondary-button"
              onClick={() => setShowForm(false)}
            >
              Cancel
            </button>

            <button
              type="submit"
              className="primary-button"
              disabled={!apiConfigured || isSubmitting}
            >
              {isSubmitting ? "Creating..." : "Create job"}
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
          onClick={() => setShowForm(true)}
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

                  <JobActivationActions
                    job={job}
                    onUpdated={() => {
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
                disabled={loadingMore}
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
