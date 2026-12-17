import { useState } from "react";
import type { FormEvent } from "react";
import { listExecutions } from "./jobApi";
import type { ExecutionItem } from "./jobApi";

type ExecutionsPageProps = { onGoToJobs: () => void };

export default function ExecutionsPage({ onGoToJobs }: ExecutionsPageProps) {
  const [jobId, setJobId] = useState("");
  const [loadedJobId, setLoadedJobId] = useState("");
  const [items, setItems] = useState<ExecutionItem[]>([]);
  const [cursor, setCursor] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState("");
  const [searched, setSearched] = useState(false);

  async function load(id: string, next?: string) {
    if (loading) return;
    setLoading(true);
    setError("");
    try {
      const result = await listExecutions(id, next);
      setItems((current) => next ? [...current, ...result.items] : result.items);
      setCursor(result.nextCursor);
      setLoadedJobId(id);
      setSearched(true);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not load executions.");
    } finally {
      setLoading(false);
    }
  }

  function handleSearch(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const id = jobId.trim();
    if (id) void load(id);
  }

  return (
    <section>
      <div className="jobs-toolbar"><div><h2>Execution history</h2><p>Review the results of scheduled job runs.</p></div></div>
      <section className="panel jobs-panel" aria-labelledby="execution-list-title">
        <div className="panel-header"><h2 id="execution-list-title">Executions</h2><p>Enter a Job ID to see its history.</p></div>
        <form className="job-form" onSubmit={handleSearch}>
          <label>Job ID<input value={jobId} onChange={(event) => setJobId(event.target.value)} placeholder="Job ID" required /></label>
          <div className="form-actions">
            <button type="button" className="secondary-button" onClick={onGoToJobs}>Go to jobs</button>
            <button type="submit" className="primary-button" disabled={loading}>{loading ? "Loading..." : "View history"}</button>
          </div>
        </form>
        {error && <div className="empty-state" role="alert">{error}</div>}
        {searched && !error && items.length === 0 && <div className="empty-state">No executions found.</div>}
        {items.map((item) => (
          <article className="panel-header" key={item.executionKey}>
            <div><h3>{item.status}</h3><p>Scheduled: {item.scheduledAt || "—"}</p><p>HTTP: {item.httpStatusCode ?? "—"} · Attempts: {item.attemptCount ?? "—"}</p>{item.errorMessage && <p>{item.errorMessage}</p>}</div>
          </article>
        ))}
        {cursor && <button type="button" className="secondary-button" disabled={loading} onClick={() => void load(loadedJobId, cursor)}>Load more</button>}
      </section>
    </section>
  );
}
