import dayInTheLife from "./formats/day-in-the-life.json";
import talkingHead from "./formats/talking-head.json";
import voiceOver from "./formats/voice-over.json";

export interface FormatShot {
  title: string;
  description: string;
  seconds: number;
  anchor: "hook" | "middle" | "ending";
  motion: "still" | "moving";
  place: "indoor" | "outdoor";
  /** The time of day to film it, as 24 hour "HH:MM". Sets the shot's reminder. */
  at?: string;
  /** What the reminder says, in the brand's voice and under ten words. */
  nudge?: string;
}

/** A template: a fixed, ordered list of shots. Bump `version` whenever its shots change, so apps know their cached copy is stale. */
export interface Format {
  id: string;
  version: number;
  name: string;
  summary: string;
  /** The brand accent the app dresses this format in (`brand/brand.json`). */
  flavour: "matcha" | "tangerine" | "lilac";
  shots: FormatShot[];
}

/** Every format the app can pick from, in the order the picker shows them. */
export const formats = [dayInTheLife, voiceOver, talkingHead] as Format[];
