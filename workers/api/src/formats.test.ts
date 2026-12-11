import { describe, expect, it } from "vitest";
import { formats } from "./formats";

describe("formats", () => {
  it("gives every format a unique id and a version", () => {
    expect(new Set(formats.map((format) => format.id)).size).toBe(formats.length);
    for (const format of formats) expect(format.version).toBeGreaterThan(0);
  });

  it.each(formats)("$name opens on a hook of 3 seconds or less", (format) => {
    expect(format.shots[0]).toMatchObject({ anchor: "hook" });
    expect(format.shots[0].seconds).toBeLessThanOrEqual(3);
    expect(format.shots.filter((shot) => shot.anchor === "hook")).toHaveLength(1);
  });

  it.each(formats)("$name gives every shot a direction and a duration", (format) => {
    for (const shot of format.shots) {
      expect(shot.title).not.toBe("");
      expect(shot.description).not.toBe("");
      expect(shot.seconds).toBeGreaterThan(0);
    }
  });

  it("makes day in the life nine shots and 30 seconds", () => {
    const format = formats.find((format) => format.id === "day-in-the-life")!;
    expect(format.shots).toHaveLength(9);
    expect(format.shots.reduce((total, shot) => total + shot.seconds, 0)).toBe(30);
  });

  it.each(formats)("$name writes any shot time as HH:MM and keeps nudges short", (format) => {
    for (const shot of format.shots) {
      if (shot.at !== undefined) expect(shot.at).toMatch(/^([01]\d|2[0-3]):[0-5]\d$/);
      if (shot.nudge !== undefined) {
        expect(shot.nudge).not.toBe("");
        expect(shot.nudge.split(/\s+/).length).toBeLessThan(10);
      }
    }
  });

  it("gives every day in the life shot a time, in order from the hook", () => {
    const format = formats.find((format) => format.id === "day-in-the-life")!;
    const times = format.shots.map((shot) => shot.at);
    for (const time of times) expect(time).toMatch(/^([01]\d|2[0-3]):[0-5]\d$/);
    expect(new Set(times).size).toBe(times.length);
    expect(times).toEqual([...times].sort());
    for (const shot of format.shots) expect(shot.nudge).toBeTruthy();
  });
});
