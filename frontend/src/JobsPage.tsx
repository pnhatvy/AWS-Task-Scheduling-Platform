import { useState } from "react";
import { CalendarClock, ListTodo } from "lucide-react";

export default function JobsPage() {
  const [showForm, setShowForm] = useState(false);
  const [method, setMethod] = useState<"GET" | "POST">("GET");

  if (showForm) {
    return (
      <section className="panel job-form-panel">
        <div className="panel-header">
          <h2>Create job</h2>
          <p>Configure a scheduled HTTP request.</p>
        </div>

        <form className="job-form" onSubmit={(event) => event.preventDefault()}>
          <div className="job-form-notice" role="status">
            Preview only — saving will be enabled after the Job API is
            connected.
          </div>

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
                />
                <small>
                  Maximum size: 16 KiB. JSON is validated by the backend.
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
            <button type="submit" className="primary-button" disabled>
              Create job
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

      <div className="jobs-notice">
        <CalendarClock size={18} />
        <span>Connect the Job API to manage scheduled jobs.</span>
      </div>

      <section className="panel jobs-panel" aria-labelledby="jobs-list-title">
        <div className="panel-header">
          <h2 id="jobs-list-title">Job list</h2>
          <p>Your scheduled jobs will appear here.</p>
        </div>

        <div className="empty-state">
          <span className="empty-icon">
            <ListTodo size={23} />
          </span>
          <h3>No jobs to display</h3>
          <p>Job data is not connected yet.</p>
        </div>
      </section>
    </section>
  );
}
