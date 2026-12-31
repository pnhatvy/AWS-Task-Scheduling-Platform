import { useEffect, useState } from "react";
import type { FormEvent } from "react";
import { listExecutions } from "./jobApi";
import type { ExecutionItem } from "./jobApi";

type ExecutionsPageProps = {
  onGoToJobs: () => void;
  initialJobId?: string;
};

type HistoryRequest = {
  jobId: string;
  cursor?: string;
};

const historyTimeFormatter = new Intl.DateTimeFormat("en-GB", {
  timeZone: "Asia/Ho_Chi_Minh",
  year: "numeric",
  month: "2-digit",
  day: "2-digit",
  hour: "2-digit",
  minute: "2-digit",
  second: "2-digit",
  hourCycle: "h23",
});

function formatTime(value?: string): string {
  if (!value) return "—";
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? "—" : historyTimeFormatter.format(date);
}

function formatNumber(value?: number): string {
  return typeof value === "number" && Number.isFinite(value)
    ? value.toLocaleString("en-GB")
    : "—";
}

export default function ExecutionsPage({
  onGoToJobs,
  initialJobId = "",
}: ExecutionsPageProps) {
  const [jobId, setJobId] = useState(initialJobId);
  const [loadedJobId, setLoadedJobId] = useState("");
  const [items, setItems] = useState<ExecutionItem[]>([]);
  const [cursor, setCursor] = useState<string | null>(null);
  const [loading, setLoading] = useState(Boolean(initialJobId));
  const [error, setError] = useState("");
  const [searched, setSearched] = useState(false);
  const [request, setRequest] = useState<HistoryRequest | null>(
    initialJobId ? { jobId: initialJobId } : null,
  );

  useEffect(() => {
    if (!request) return;
    const controller = new AbortController();
    const currentRequest = request;

    async function fetchHistory() {
      try {
        const result = await listExecutions(
          currentRequest.jobId,
          currentRequest.cursor,
          controller.signal,
        );
        if (controller.signal.aborted) return;

        setItems((current) => {
          if (!currentRequest.cursor) return result.items;
          // Pagination can overlap while execution records are being updated.
          const byKey = new Map(
            [...current, ...result.items].map((item) => [item.executionKey, item]),
          );
          return [...byKey.values()];
        });
        setCursor(result.nextCursor);
        setLoadedJobId(currentRequest.jobId);
        setSearched(true);
      } catch (caught) {
        if (controller.signal.aborted) return;
        const detail = caught instanceof Error
          ? caught.message
          : "Could not load executions.";
        setError(`Could not load history for ${currentRequest.jobId}. ${detail}`);
      } finally {
        if (!controller.signal.aborted) setLoading(false);
      }
    }

    void fetchHistory();
    return () => controller.abort();
  }, [request]);

  function loadHistory(id: string, next?: string) {
    if (loading) return;
    setError("");

    if (!next) {
      // A new search must never display the preceding Job's results on failure.
      setItems([]);
      setCursor(null);
      setLoadedJobId("");
      setSearched(false);
    }

    if (!id) {
      setRequest(null);
      setError("Enter a Job ID.");
      return;
    }

    setJobId(id);
    setLoading(true);
    setRequest({ jobId: id, cursor: next });
  }

  function handleSearch(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    loadHistory(jobId.trim());
  }

  return (
    <section>
      <div className="jobs-toolbar">
        <div>
          <h2>Execution history</h2>
          <p>Review the results of scheduled job runs.</p>
        </div>
      </div>

      <section className="panel jobs-panel" aria-labelledby="execution-list-title">
        <div className="panel-header">
          <h2 id="execution-list-title">Executions</h2>
          <p>Select View history from a Job, or enter a Job ID below.</p>
          <p>All times: Asia/Ho_Chi_Minh (UTC+07:00).</p>
        </div>

        <form className="job-form" onSubmit={handleSearch}>
          <label>
            Job ID
            <input
              value={jobId}
              onChange={(event) => setJobId(event.target.value)}
              placeholder="Job ID"
              disabled={loading}
              required
            />
          </label>
          <div className="form-actions">
            <button type="button" className="secondary-button" onClick={onGoToJobs}>
              Go to jobs
            </button>
            <button type="submit" className="primary-button" disabled={loading}>
              {loading ? "Loading..." : searched && jobId.trim() === loadedJobId
                ? "Refresh history" : "View history"}
            </button>
          </div>
        </form>

        {loadedJobId && (
          <div className="panel-header execution-record" role="status">
            <p>Results for Job ID: <strong>{loadedJobId}</strong></p>
          </div>
        )}
        {loading && (
          <div className="empty-state" role="status">
            {request?.cursor ? "Loading more executions..." : "Loading execution history..."}
          </div>
        )}
        {error && <div className="empty-state" role="alert">{error}</div>}
        {searched && !loading && !error && items.length === 0 && (
          <div className="empty-state">No executions found for this Job.</div>
        )}

        {items.map((item) => (
          <article className="panel-header execution-record" key={item.executionKey}>
            <h3>{item.status}</h3>
            <p>HTTP: {item.httpStatusCode ?? "—"} · Attempts: {formatNumber(item.attemptCount)} · Retries: {formatNumber(item.retryCount)}</p>
            {(item.httpMethod || item.endpoint) && (
              <p>{item.httpMethod ?? "—"} · {item.endpoint ?? "—"}</p>
            )}
            <dl className="execution-metadata">
              <div><dt>Scheduled</dt><dd>{formatTime(item.scheduledAt)}</dd></div>
              <div><dt>Started</dt><dd>{formatTime(item.startedAt)}</dd></div>
              <div><dt>Finished</dt><dd>{formatTime(item.finishedAt)}</dd></div>
              <div><dt>Execution duration (ms)</dt><dd>{formatNumber(item.durationMs)}</dd></div>
              <div><dt>Schedule-to-start delay (ms)</dt><dd>{formatNumber(item.scheduleDelayMs)}</dd></div>
            </dl>
            {item.executionId && <p>Execution ID: {item.executionId}</p>}
            {item.errorCode && <p>Error: {item.errorCode}</p>}
            {item.errorMessage && <p>{item.errorMessage}</p>}
          </article>
        ))}

        {cursor && loadedJobId && (
          <div className="panel-header">
            <button
              type="button"
              className="secondary-button"
              disabled={loading}
              onClick={() => loadHistory(loadedJobId, cursor)}
            >
              {loading ? "Loading..." : "Load more"}
            </button>
          </div>
        )}
      </section>
    </section>
  );
}
