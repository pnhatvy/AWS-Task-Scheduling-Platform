import { useState } from "react";
import JobsPage from "./JobsPage";
import ExecutionsPage from "./ExecutionsPage";
import {
  Activity,
  CalendarClock,
  ChevronRight,
  Clock3,
  LayoutDashboard,
  ListTodo,
} from "lucide-react";
import "./App.css";

type Page = "Dashboard" | "Jobs" | "Executions";

const navigation: { label: Page; icon: typeof LayoutDashboard }[] = [
  { label: "Dashboard", icon: LayoutDashboard },
  { label: "Jobs", icon: ListTodo },
  { label: "Executions", icon: Activity },
];

const descriptions: Record<Page, string> = {
  Dashboard: "Manage scheduled jobs and review execution history.",
  Jobs: "Manage the HTTP tasks you want to run on a schedule.",
  Executions: "Review the history and outcome of your scheduled tasks.",
};

function App() {
  const [page, setPage] = useState<Page>("Jobs");
  const [historyJobId, setHistoryJobId] = useState("");

  function openJobHistory(jobId: string) {
    setHistoryJobId(jobId);
    setPage("Executions");
  }

  return (
    <div className="app-shell">
      <aside className="sidebar">
        <div className="brand">
          <span className="brand-icon">
            <CalendarClock size={21} />
          </span>
          <div>
            <strong>Task Scheduling</strong>
            <span>Platform</span>
          </div>
        </div>

        <div className="nav-label">WORKSPACE</div>
        <nav className="navigation" aria-label="Main navigation">
          {navigation.map(({ label, icon: Icon }) => (
            <button
              key={label}
              className={`nav-item ${page === label ? "active" : ""}`}
              onClick={() => setPage(label)}
              aria-current={page === label ? "page" : undefined}
            >
              <Icon size={19} />
              <span>{label}</span>
              {page === label && (
                <ChevronRight className="nav-arrow" size={16} />
              )}
            </button>
          ))}
        </nav>

        <div className="sidebar-footer">
          <span className="status-dot" aria-hidden="true" />
          Scheduling workspace
        </div>
      </aside>

      <div className="workspace">
        <header className="topbar">
          <div className="breadcrumb">
            <span>Workspace</span>
            <ChevronRight size={15} />
            <strong>{page}</strong>
          </div>
        </header>

        <main className="content">
          <section className="page-heading">
            <div>
              <div className="eyebrow">TASK SCHEDULING PLATFORM</div>
              <h1>{page}</h1>
              <p>{descriptions[page]}</p>
            </div>
          </section>

          {page === "Dashboard" ? (
            <>
              <section className="welcome-card">
                <div className="welcome-copy">
                  <span className="welcome-icon">
                    <Clock3 size={23} />
                  </span>
                  <div>
                    <h2>Your scheduling workspace</h2>
                    <p>
                      Create scheduled HTTP jobs and review their execution
                      history in one place.
                    </p>
                  </div>
                </div>
              </section>

              <section className="panel" aria-labelledby="workspace-actions-title">
                <div className="panel-header">
                  <h2 id="workspace-actions-title">Workspace shortcuts</h2>
                  <p>Choose a task to get started.</p>
                </div>

                <article className="panel-header">
                  <h3>Scheduled jobs</h3>
                  <p>Create and edit HTTP jobs, activate their schedules, or remove jobs.</p>
                  <button
                    type="button"
                    className="secondary-button"
                    style={{ marginTop: 12 }}
                    onClick={() => setPage("Jobs")}
                  >
                    Open jobs
                  </button>
                </article>

                <article className="panel-header">
                  <h3>Execution history</h3>
                  <p>Review outcomes, HTTP status, attempts and execution timing by Job ID.</p>
                  <button
                    type="button"
                    className="secondary-button"
                    style={{ marginTop: 12 }}
                    onClick={() => {
                      setHistoryJobId("");
                      setPage("Executions");
                    }}
                  >
                    Open execution history
                  </button>
                </article>
              </section>
            </>
          ) : page === "Jobs" ? (
            <JobsPage onViewHistory={openJobHistory} />
          ) : (
            <ExecutionsPage
              key={historyJobId || "manual-history"}
              initialJobId={historyJobId}
              onGoToJobs={() => setPage("Jobs")}
            />
          )}
        </main>
      </div>
    </div>
  );
}

export default App;
