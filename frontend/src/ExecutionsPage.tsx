import { Activity, ListTodo } from "lucide-react";

type ExecutionsPageProps = {
  onGoToJobs: () => void;
};

export default function ExecutionsPage({ onGoToJobs }: ExecutionsPageProps) {
  return (
    <section>
      <div className="jobs-toolbar">
        <div>
          <h2>Execution history</h2>
          <p>Review the results of scheduled job runs.</p>
        </div>
      </div>

      <div className="jobs-notice">
        <Activity size={18} />
        <span>
          Execution history is available for each job after the API is
          connected.
        </span>
      </div>

      <section
        className="panel jobs-panel"
        aria-labelledby="execution-list-title"
      >
        <div className="panel-header">
          <h2 id="execution-list-title">Executions</h2>
          <p>Select a job to review its execution history.</p>
        </div>

        <div className="empty-state">
          <span className="empty-icon">
            <ListTodo size={23} />
          </span>
          <h3>No execution history to display</h3>
          <p>Job and execution data are not connected yet.</p>

          <button
            type="button"
            className="secondary-button execution-jobs-button"
            onClick={onGoToJobs}
          >
            Go to jobs
          </button>
        </div>
      </section>
    </section>
  );
}
