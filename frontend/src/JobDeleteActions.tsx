import { useRef, useState } from "react";
import { deleteJob, getJob } from "./jobApi";
import type { JobListItem } from "./jobApi";

type JobDeleteActionsProps = {
  job: JobListItem;
  disabled: boolean;
  onBusyChange: (busy: boolean) => void;
  onDeleted: (job: JobListItem) => void;
};

export default function JobDeleteActions({
  job,
  disabled,
  onBusyChange,
  onDeleted,
}: JobDeleteActionsProps) {
  const inFlight = useRef(false);
  const [pending, setPending] = useState(false);
  const [needsReview, setNeedsReview] = useState(false);
  const [confirmed, setConfirmed] = useState(false);
  const [error, setError] = useState("");

  const eligible = ["ACTIVE", "PAUSED", "ERROR"].includes(job.status);

  async function handleDelete() {
    if (disabled || inFlight.current || needsReview || confirmed || !eligible) {
      return;
    }

    inFlight.current = true;
    setPending(true);
    setError("");
    onBusyChange(true);

    let deleteRequested = false;

    try {
      const current = await getJob(job.jobId);

      if (!["ACTIVE", "PAUSED", "ERROR"].includes(current.status)) {
        throw new Error("This job cannot be deleted in its current state.");
      }

      const accepted = window.confirm(
        `Delete this scheduled job?\n\n` +
          `Name: ${current.name}\n` +
          `Job ID: ${current.jobId}\n\n` +
          `Its schedule will be removed and the job marked as deleted.\n` +
          `Existing execution history and logs will be retained.`,
      );

      if (!accepted) return;

      deleteRequested = true;

      await deleteJob(current.jobId);

      setConfirmed(true);
      onDeleted(current);
    } catch (cause) {
      const message =
        cause instanceof Error ? cause.message : "Could not delete the job.";

      if (deleteRequested) {
        setNeedsReview(true);
        setError(
          `${message} Deletion could not be confirmed. ` +
            `Check the job and schedule state before trying again.`,
        );
      } else {
        setError(message);
      }
    } finally {
      inFlight.current = false;
      setPending(false);
      onBusyChange(false);
    }
  }

  return (
    <div>
      <button
        type="button"
        className="secondary-button"
        disabled={disabled || pending || needsReview || confirmed || !eligible}
        onClick={() => void handleDelete()}
      >
        {pending
          ? "Working..."
          : confirmed
            ? "Deleted"
            : needsReview
              ? "Check deletion"
              : "Delete"}
      </button>

      {error && <p role="alert">{error}</p>}
    </div>
  );
}
