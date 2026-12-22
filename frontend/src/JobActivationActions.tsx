import { useRef, useState } from "react";
import { activateJob, getJob } from "./jobApi";
import type { JobListItem } from "./jobApi";

type JobActivationActionsProps = {
  job: JobListItem;
  onUpdated: () => void;
};

export default function JobActivationActions({
  job,
  onUpdated,
}: JobActivationActionsProps) {
  const inFlight = useRef(false);
  const [pending, setPending] = useState(false);
  const [confirmed, setConfirmed] = useState(false);
  const [needsReview, setNeedsReview] = useState(false);
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");

  const eligible = job.status === "ACTIVE" && job.scheduleState === "DISABLED";

  const alreadyActivated =
    job.status === "ACTIVE" && job.scheduleState === "ENABLED";

  async function handleActivate() {
    if (inFlight.current || needsReview || confirmed || !eligible) {
      return;
    }

    const accepted = window.confirm(
      `Activate this scheduled job?\n\n` +
        `Name: ${job.name}\n` +
        `Job ID: ${job.jobId}\n` +
        `Schedule: ${job.scheduleExpression}\n\n` +
        `The Worker will run according to this schedule.`,
    );

    if (!accepted) return;

    inFlight.current = true;
    setPending(true);
    setMessage("");
    setError("");

    let activationRequestStarted = false;

    try {
      const latest = await getJob(job.jobId);

      if (latest.status !== "ACTIVE" || latest.scheduleState !== "DISABLED") {
        setMessage(
          "The job state has changed. The list was refreshed; no activation request was sent.",
        );
        onUpdated();
        return;
      }

      if (!Number.isSafeInteger(latest.version) || latest.version < 1) {
        throw new Error("The API returned an invalid job version.");
      }

      activationRequestStarted = true;

      const activated = await activateJob(job.jobId, latest.version);

      if (
        activated.jobId !== job.jobId ||
        activated.status !== "ACTIVE" ||
        activated.scheduleState !== "ENABLED"
      ) {
        throw new Error(
          "The activation response did not confirm the expected job state.",
        );
      }

      setConfirmed(true);
      setMessage(
        "Activation confirmed. The schedule is enabled; execution history will appear after the Worker runs.",
      );
      onUpdated();
    } catch (caught) {
      const detail =
        caught instanceof Error
          ? caught.message
          : "The request could not be completed.";

      if (activationRequestStarted) {
        setNeedsReview(true);
        setError(
          `${detail} Check the job, Scheduler and logs before retrying. Do not submit activation again.`,
        );
      } else {
        setError(detail);
      }
    } finally {
      inFlight.current = false;
      setPending(false);
    }
  }

  let buttonLabel = "Activate";

  if (pending) {
    buttonLabel = "Activating…";
  } else if (needsReview) {
    buttonLabel = "Needs review";
  } else if (confirmed || alreadyActivated) {
    buttonLabel = "Activated";
  } else if (job.status === "ACTIVATING") {
    buttonLabel = "Activation pending";
  }

  return (
    <div style={{ marginTop: 12 }}>
      <button
        type="button"
        className="primary-button"
        disabled={pending || needsReview || confirmed || !eligible}
        onClick={() => void handleActivate()}
      >
        {buttonLabel}
      </button>

      {message && (
        <p role="status" style={{ marginTop: 8 }}>
          {message}
        </p>
      )}

      {error && (
        <p role="alert" style={{ marginTop: 8, color: "#b91c1c" }}>
          {error}
        </p>
      )}
    </div>
  );
}
