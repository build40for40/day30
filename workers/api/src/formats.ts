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
  /** Optional extra angles of the same moment, offered after the main take lands. Never needed to fill the shot. */
  angles?: FormatAngle[];
  /** One or two lines shown in the shot box before recording, for shots that are easy to get wrong. */
  setup?: string[];
  /** Advice that only helps before the creator gets there, sent with the shot's reminder. */
  prep?: string;
}

/** Coverage: another angle on a shot, so the edit has options. */
export interface FormatAngle {
  /** One or two words, shown on the chip and on the take ("Close", "Wide", "Shorter"). */
  label: string;
  /** One line a stranger could follow. */
  direction: string;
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
