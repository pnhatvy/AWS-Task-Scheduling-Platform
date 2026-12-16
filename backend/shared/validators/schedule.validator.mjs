import { ERROR_CODE } from "../constants/error-codes.mjs";
import { AppError } from "../utils/app-error.mjs";

function invalidSchedule() {
  return new AppError(ERROR_CODE.INVALID_SCHEDULE, "Invalid schedule expression");
}

export function validateScheduleExpression(expression) {
  const value = expression.trim();

  const rateMatch = value.match(/^rate\(([1-9]\d*) (minute|minutes|hour|hours|day|days)\)$/);

  if (rateMatch) {
    const amount = Number(rateMatch[1]);
    const unit = rateMatch[2];

    if (!Number.isSafeInteger(amount)) {
      throw invalidSchedule();
    }

    if ((amount === 1 && unit.endsWith("s")) || (amount > 1 && !unit.endsWith("s"))) {
      throw invalidSchedule();
    }

    return value;
  }

  const cronMatch = value.match(/^cron\(([^()]+)\)$/);

  if (cronMatch) {
    const fields = cronMatch[1].trim().split(/\s+/);

    if (fields.length !== 6) {
      throw invalidSchedule();
    }

    const [minute, hour, dayOfMonth, month, dayOfWeek, year] = fields;

    const validCharacters = /^[0-9A-Z*,?/#LW-]+$/i;

    if (!fields.every((field) => validCharacters.test(field))) {
      throw invalidSchedule();
    }

    if ((dayOfMonth === "?") === (dayOfWeek === "?")) {
      throw invalidSchedule();
    }

    const numericFields = [
      [minute, 0, 59],
      [hour, 0, 23],
      [dayOfMonth, 1, 31],
      [month, 1, 12],
      [dayOfWeek, 1, 7],
      [year, 1970, 2199],
    ];

    for (const [field, min, max] of numericFields) {
      if (/^\d+$/.test(field)) {
        const number = Number(field);

        if (number < min || number > max) {
          throw invalidSchedule();
        }
      }
    }

    return `cron(${fields.join(" ")})`;
  }

  throw invalidSchedule();
}

export function validateTimezone(timezone) {
  try {
    new Intl.DateTimeFormat("en-US", {
      timeZone: timezone,
    });

    return timezone;
  } catch {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid timezone");
  }
}
