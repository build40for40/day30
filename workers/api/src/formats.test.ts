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

  it("makes day in the life nine shots and 30 seconds", () => {
    const format = formats.find((format) => format.id === "day-in-the-life")!;
    expect(format.shots).toHaveLength(9);
    expect(format.shots.reduce((total, shot) => total + shot.seconds, 0)).toBe(30);
  });
});
