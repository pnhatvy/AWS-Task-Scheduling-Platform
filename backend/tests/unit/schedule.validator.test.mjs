import { describe, expect, it } from "vitest";

import {
  validateScheduleExpression,
  validateTimezone,
} from "../../shared/validators/schedule.validator.mjs";

describe("Schedule Validator", () => {
  it.each([
    "rate(1 minute)",
    "rate(5 minutes)",
    "rate(2 hours)",
    "rate(1 day)",
    "cron(0 7 * * ? *)",
    "cron(30 8 ? * MON-FRI *)",
  ])("accepts supported expression: %s", (expression) => {
    expect(validateScheduleExpression(expression)).toBe(expression);
  });

  it.each([
    "rate(0 minutes)",
    "rate(1 minutes)",
    "rate(2 minute)",
    "rate(10 seconds)",
    "cron(0 7 * * *)",
    "cron(60 7 * * ? *)",
    "cron(0 24 * * ? *)",
    "cron(0 7 * * * *)",
    "invalid-schedule",
  ])("rejects invalid expression: %s", (expression) => {
    expect(() => validateScheduleExpression(expression)).toThrow("Invalid schedule expression");
  });

  it("accepts the default timezone", () => {
    expect(validateTimezone("Asia/Ho_Chi_Minh")).toBe("Asia/Ho_Chi_Minh");
  });

  it("rejects invalid timezone", () => {
    expect(() => validateTimezone("Invalid/Timezone")).toThrow("Invalid timezone");
  });
});
