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

  it("dresses each format in its own flavour", () => {
    expect(new Set(formats.map((format) => format.flavour)).size).toBe(formats.length);
  });

  it.each([
    ["day-in-the-life", 9, 30],
    ["voice-over", 12, 36],
    ["talking-head", 9, 42],
  ])("makes %s %i shots and %i seconds", (id, shots, seconds) => {
    const format = formats.find((format) => format.id === id)!;
    expect(format.shots).toHaveLength(shots);
    expect(format.shots.reduce((total, shot) => total + shot.seconds, 0)).toBe(seconds);
  });
});
