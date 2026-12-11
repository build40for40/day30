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

  it("lists the formats in the order the picker shows them", () => {
    expect(formats.map((format) => format.id)).toEqual(["day-in-the-life", "voice-over", "talking-head"]);
  });

  it.each(formats)("$name ends on its last shot, and only there", (format) => {
    expect(format.shots.at(-1)).toMatchObject({ anchor: "ending" });
    expect(format.shots.filter((shot) => shot.anchor === "ending")).toHaveLength(1);
  });

  it.each(formats)("$name mixes still and moving, indoor and outdoor", (format) => {
    expect(new Set(format.shots.map((shot) => shot.motion)).size).toBe(2);
    expect(new Set(format.shots.map((shot) => shot.place)).size).toBe(2);
  });

  it.each([
    { id: "day-in-the-life", shots: 9, seconds: 30 },
    { id: "voice-over", shots: 6, seconds: 45 },
    { id: "talking-head", shots: 4, seconds: 60 },
  ])("makes $id $shots shots and $seconds seconds", ({ id, shots, seconds }) => {
    const format = formats.find((format) => format.id === id)!;
    expect(format.shots).toHaveLength(shots);
    expect(format.shots.reduce((total, shot) => total + shot.seconds, 0)).toBe(seconds);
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

  it.each(formats)("$name keeps coverage optional and short", (format) => {
    for (const shot of format.shots) {
      expect((shot.angles ?? []).length).toBeLessThanOrEqual(2);
      for (const angle of shot.angles ?? []) {
        expect(angle.label.split(" ").length).toBeLessThanOrEqual(2);
        expect(angle.direction).not.toBe("");
      }
      expect((shot.setup ?? []).length).toBeLessThanOrEqual(3);
      for (const line of shot.setup ?? []) expect(line).not.toBe("");
      if (shot.prep !== undefined) expect(shot.prep).not.toBe("");
    }
  });

  it.each(formats)("$name asks for another version of the hook", (format) => {
    expect(format.shots[0].angles?.length).toBeGreaterThan(0);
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
