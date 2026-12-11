# Product requirements

What Shotlist has to do for the creator, screen by screen, and what "done" means for each piece. Written on 11 December 2026 from Samira's eight-step journey. How it's built is in [`ARCHITECTURE.md`](ARCHITECTURE.md), how it looks and sounds is in `brand/brand.json`, and this file follows both.

## Done today

One person can sign in on a real phone, pick a template, fill every box in its shot grid by filming or from the camera roll, choose a take for each box, and get the chosen clips out of the app in order.

The app joins the chosen takes into one video to share, but there's no editing in it (see `ARCHITECTURE.md`). The journey's last two steps were "stitch" and "edit after"; they are now "pick a take" and "hand off", and hand off does the stitching.

## Who it's for

Early to mid tier creators: roughly 10k to 250k followers, making content as a side hustle next to a job, with no team. Advanced creators with their own system are not the target today.

- They forget to film. Days pass with nothing captured, and a day in the life can't be reshot.
- Knowing what to film is harder than editing.
- The hook in the first few seconds matters most and is the shot most often forgotten.

## The journey

The shot grid is home: the creator leaves it to fill one box and comes back to it until the grid is full.

```mermaid
flowchart LR
  A["1. Sign in"] --> B["2. Pick a template"]
  B --> C["3. Shot grid<br/>6. summary bar"]
  C -- "tap a box" --> D["4 and 5. Shot box<br/>film, or pick from camera roll"]
  D -- "clip lands in the box" --> C
  D -- "several takes" --> E["7. Pick a take"]
  E --> C
  C -- "every box has a chosen take" --> F["8. Hand off<br/>share video, export clips"]
```

1. **Sign in.** The creator logs into their own account.
2. **Pick a template.** Three to choose from: talking head, day in the life, voice over.
   - **Say your plan.** Before the grid comes up, the creator can say their ideas or plan for the day out loud. Added on 11 December, requirement 18.
3. **See the shot grid.** The template opens as a grid of boxes, three across, one box per shot. Day in the life is a 3 by 3. The grid is heading for a vertical camera view with the boxes laid over it, like Instagram's record screen (requirement 19).
4. **Read a box.** Each box has a short description of the shot and how long it needs to be, and can hold video.
5. **Fill a box.** Tapping a box opens it to film the shot, or to pick a clip from the camera roll, which scrolls along the bottom.
6. **Watch progress.** A summary bar at the top of the grid shows how many shots are done and updates as each box is filled.
7. **Pick a take.** A box can hold several takes. The creator chooses the one to keep.
8. **Hand off.** Two ways out, both in grid order. Share video joins the chosen takes into one video for TikTok, Instagram or YouTube. Export clips puts them in a Photos album on iPhone, then sends them as separate files to Photos, Files, Dropbox, CapCut or any app that takes several videos.

## Screens

Unbranded wireframes: layout and content only. Build them with the components and tokens in `brand/brand.json`.

![The six screens side by side](docs/wireframes/all-six-screens.png)

| Screen | Journey steps | Wireframe | What's on it |
| --- | --- | --- | --- |
| Sign in | 1 | [1-sign-in.png](docs/wireframes/1-sign-in.png) | Logo, one line of what you get, one button. Opens WorkOS in the browser and returns to the template picker. |
| Pick a template | 2 | [2-pick-a-template.png](docs/wireframes/2-pick-a-template.png) | Three cards, each with the template's name, one line, its shot count and running time. |
| Shot grid | 3, 4, 6 | [3-shot-grid.png](docs/wireframes/3-shot-grid.png) | Summary bar (shots done, seconds filmed of the total), the grid, and the hand-off button. An empty box is dashed; a filled one is solid. Each box shows its number, direction, duration and clip count. |
| Shot box | 4, 5 | [4-5-shot-box.png](docs/wireframes/4-5-shot-box.png) | The shot's direction and duration, the camera preview, the record button, and a strip of recent camera roll videos along the bottom. |
| Pick a take | 7 | [7-pick-a-take.png](docs/wireframes/7-pick-a-take.png) | The box's takes as 9:16 thumbnails, three across, with the chosen one marked. This is the brand's take grid. |
| Hand off | 8 | [8-hand-off.png](docs/wireframes/8-hand-off.png) | The chosen takes listed in order with durations, then two buttons: Share video (primary) and Export clips. The wireframe still shows the old labels. |

## Requirements

Must means today's build fails without it. Should means build it once the musts work on a phone. Later means not today.

| # | Requirement | Priority | Done when |
| --- | --- | --- | --- |
| 1 | Sign in to your own account | Must | A signed-out creator can't reach the grid; a signed-in one lands on templates |
| 2 | Pick one of three templates | Must | Tapping a template makes a project and opens its shot grid |
| 3 | Shot grid, three boxes across, one per shot | Must | Every shot in the template has a box, in order, hook first |
| 4 | Description and duration on every box | Must | Each box shows one line of direction and its seconds |
| 5 | Film a shot from its box | Must | The camera opens with the direction on screen, the take is saved to the camera roll and lands in that box |
| 6 | Fill a box from the camera roll | Must | A strip of recent videos scrolls along the bottom of the box, and tapping one fills it |
| 7 | Summary bar of shots done | Must | The bar reads the right count after every fill and every removal |
| 8 | A box holds several takes, one chosen | Must | A second take can be added, and exactly one is marked as chosen. A box with one clip needs no pick |
| 9 | Export clips | Must | With every box filled, Export clips puts the chosen takes in a Photos album named after the project on iOS ("Shotlist: Day in the life, 11 Dec", in grid order, reused when exporting again), then opens the share sheet with every chosen take as its own file, named in grid order (`01 Hook, today's promise.mov`), and saving them to Files or Dropbox keeps that order |
| 10 | Grid and progress survive closing the app | Must | Reopening shows the same grid with the same boxes filled |
| 11 | Recording stops at the shot's duration | Should | A 2 second shot can't run to 10 |
| 12 | Share video | Should | Share video joins the chosen takes in grid order, each cut to its shot's duration and cropped to 9:16, saves the video to the camera roll and opens the share sheet with it |
| 13 | Reminders through the day | Should | A notification arrives at a shot's time and opens its box |
| 14 | A missing clip is shown, not hidden | Should | A box whose video was deleted from the camera roll says so and can be refilled |
| 15 | Teleprompter and script from a voice dump | Later | |
| 16 | Shot lists tailored by the agent | Later | |
| 17 | Editing in the app | Later | Only if handing off to an editor proves not to be enough. Stitching moved to requirement 12 |
| 18 | Say your ideas or plan for the day after picking a template | Should | Between the picker and the grid, the creator can talk, sees their words written down, and can skip. What they said is kept with the project |
| 19 | The shot grid sits over a vertical camera view | Should | The grid screen is a 9:16 camera view with the summary bar and the shot boxes laid over it and a record button at the bottom, like Instagram's record screen |
| 20 | Export to Instagram, TikTok and CapCut | Should | Share video reaches Instagram and TikTok from the share sheet, and CapCut gets the clips through Export clips or from the camera roll |
| 21 | Ask for another angle after a take lands | Should | After a shot's main take lands, a chip above the record button offers the next angle from its `angles` that has no take yet. Tapping it records a take labelled with that angle; a shot with no angles shows no chip |
| 22 | Setup lines for shots that are easy to get wrong | Should | A shot's `setup` lines show in its box before recording, and a time-lapse can set a reminder to stop it, timed by `lib/clock.dart` |
| 23 | Prep advice in the reminder | Should | A shot with `prep` sends it as its reminder's text, and the reminder still opens that shot's box |
| 24 | Angle dots on the grid | Later | A box with angles shows one dot per angle, filled once that angle has a take. The summary bar still counts only the main take |
| 25 | Takes labelled by angle | Later | On Pick a take, a take filmed from an angle chip shows that angle's label, and the label survives closing the app |
| 26 | A Spare shots box for B-roll | Later | The grid ends with a Spare shots box of generic B-roll that never counts towards the summary bar or blocks hand off, and Export clips sends its clips after the main ones |
| 27 | Import a photo or video from the phone | Must | A labelled + tile sits after the last item in the shot box’s gallery and is available when the gallery is empty. It opens the phone’s photo and video picker. The selected item fills the current shot or adds a take and stays available after reopening the app. A photo plays as a still for the shot’s target duration in Share video. Cancelling leaves the shot unchanged, and a failed import shows an error so the creator can retry. |
| 28 | Focus, zoom and exposure in the shot box | Should | Tapping the live preview focuses on that point and shows a focus indicator. The creator can lock focus, see when it is locked, and unlock it to restore autofocus. Zoom and exposure compensation controls show the current values and stay within the active camera’s supported ranges. Unsupported controls are unavailable, and recording and gallery import still work if a control fails. |

Requirements 18 to 20 were added by Samira on 11 December, after the first two slices were built.

- **18 feeds Ghita's logic.** What the shots are for a given plan is Ghita's to define and push. The app also has a memory of things it has learnt about the creator (`lib/data/memories_repository.dart`), and the plan is read alongside it. Until that logic lands, the plan is saved and the template's fixed shots are shown.
- **19 replaces the plain grid** from slice 3 once filming works. The data and the summary bar stay as they are.
- **20 is requirement 12 with names on it.** The app still posts nothing itself: it opens the other app with the video or the clips.

Requirements 21 to 26 are director's coverage, added on 11 December: see "Coverage" under the templates. Each has a card under "Director's coverage: options for every shot" on the `day30` board.

Hand off changed on 11 December, after Samira's requirements went in. It now has two buttons, Share video and Export clips, and Export clips starts with a Photos album on iOS only, since an album there holds references but on Android means copying every take (see "Handing off" in `ARCHITECTURE.md`). Requirement 9 comes before 12 because it's the smaller build: Share video needs a platform channel on each side.

## The templates

A template is a fixed, ordered list of shots, written by us and served as data by `GET /formats`. The three below are first drafts to argue with: Ghita defines the real ones.

Every template follows the same rules:

- The first shot is a hook of 3 seconds or less.
- Each shot has a one-line direction a stranger could follow, and a duration in seconds.
- Shots mix static and moving, indoor and outdoor.
- Cuts land every 2 to 5 seconds, to match short-video pacing.
- Each shot can carry a time of day, which sets its reminder.
- Each shot can carry coverage (below). It's always optional.

### Coverage

A real assistant director makes sure every moment has options, so one bad take never leaves a hole in the edit. A template gives that in three optional fields per shot, all written by us like the shots themselves, so there's still no video analysis:

- **`angles`**: up to two extra angles on the same moment, each a `label` of one or two words ("Close", "Wide", "Shorter") and a one-line `direction`. The shot box offers them after the main take lands, since the camera's already up and the creator's already there (requirement 21). A shot is filled by its main take alone, and angles never block hand off.
- **`setup`**: up to three lines shown before recording, for shots that are easy to get wrong, like time-lapses, top down shots and walking shots (requirement 22). The app can't tell whether a time-lapse is working, so it says how to set one up instead.
- **`prep`**: one line that only helps before the creator gets there, sent with the shot's reminder (requirement 23).

Where it shows, in order of value: the chip in the shot box after a take, the setup lines in the shot box, the reminder, dots on the grid (24), labels on Pick a take (25), and a Spare shots box for B-roll (26). The template picker and hand off never show coverage: one is too early and the other too late.

Start small. The hook always asks for another version, because it matters most and gets fluffed most. Beyond that, only the shots where options matter most get angles, so the creator isn't handed 27 chores instead of 9. If nobody films the extras, cut them.

| Template | Shots | Grid | Running time |
| --- | --- | --- | --- |
| Day in the life | 9 | 3 by 3 | About 30 seconds |
| Voice over | 12 | 3 by 4 | About 36 seconds |
| Talking head | 9 | 3 by 3 | About 42 seconds |

**Day in the life (build this one first)**

1. Hook: say today's promise to camera, 3s
2. Morning ritual, hands only, 2s
3. Commute time-lapse, 4s
4. Sitting down to work, 2s
5. Lunch, top down, 3s
6. Midday walk, feet only, 3s
7. The thing you made, close up, 4s
8. Room emptying, time-lapse, 5s
9. Sign-off, one line, walking, 4s

Coverage on day in the life: the hook asks for a shorter version and a walking one, lunch for a close up and a wide, the thing you made for a wide and a detail, and the sign-off for one more take. The hook, the two time-lapses, lunch and the walk get setup lines, and the commute and lunch get prep advice. The other two templates get coverage when they're written as data.

**Voice over**

Result glimpse, starting point, the changes, the result: something new every 3 seconds, as `docs/instagram-reels-format-research.md` recommends.

1. Hook: a glimpse of the result, 3s
2. The odd detail, up close, 3s
3. Wide shot that sets the place, 3s
4. The starting point, 3s
5. Hands get started, top down, 3s
6. First change, close up, 3s
7. Over your shoulder, 3s
8. Second change, from the side, 3s
9. A real sound, 2s
10. Third change, slow push in, 3s
11. The result, walk round it, 4s
12. You, using it or reacting, 3s

**Talking head**

Hook, the problem, lessons, sign-off, as one take per line with two cutaways. The lessons hold for 6 seconds, the 4 to 6 second hold the research allows for a spoken point.

1. Hook: your claim in one line, 3s
2. The problem, as most people see it, 5s
3. Why that's wrong, 5s
4. Cutaway: show the problem, 3s
5. Lesson one, 6s
6. Lesson two, 6s
7. Cutaway: the proof, 3s
8. Lesson three, 6s
9. Sign-off: the line to repeat, 5s

The first drafts were 6 shots in 45 seconds and 4 shots in 60, which broke the 2 to 5 second rule above. These are still drafts for Ghita to replace.

Day in the life has a known weakness: the story of the day isn't known in the morning. The shots above are chosen to work whatever happens, and shot 7 is the only one that depends on the day.

## Build order

Each slice is one pull request that leaves `main` working. Camera, camera roll and handoff can only be proven on a real phone, so those pull requests name the device they were tried on.

1. **Sign-in on a real phone.** It's on `main` but hasn't been tried on a device.
2. **Templates as data.** `GET /formats` serves day in the life; the picker lists what it returns.
3. **Shot grid with the summary bar**, reading a project from SQLite, with boxes filled by hand in the test panel.
4. **Fill a box from the camera roll.**
5. **Film a shot from its box.**
6. **Takes and the chosen take.**
7. **Hand off: export clips** (requirement 9).
8. **The other two templates**, as data only.
9. **Say your plan** (requirement 18), saved with the project.
10. **The grid over the camera** (requirement 19).
11. **Share video, stitched on the phone** (requirements 12 and 20).
12. **The other shoulds**, in the order of the table. Coverage (21 to 23) comes after reminders (13), since 23 rides on them.

## The brand on these screens

Agreed with Samira on 11 December: the shot list is a grid of boxes, not a list of rows. `brand/brand.json` now has the shot box (empty, next to film, filled and clip missing), the hook box, the summary bar, the template card, the camera roll strip and the hand off row, and `brand/guidelines.html` draws all six screens in the brand.

## Out of scope today

- Captions, music, effects and transitions. Share video only joins and trims the chosen takes.
- Video analysis of any kind. Templates are written by hand.
- Calendar-aware or location-aware reminders.
- Posting to any platform from the app. Share video opens Instagram or TikTok with the video; the creator posts from there.
- A second phone, sharing or collaboration.
- App store submission.

## Open questions

- [ ] Are reminders in for today? This file keeps them as a should, after the eight steps work.
- [ ] One template or three today? This file says build day in the life end to end, then add the other two as data.
- [ ] Is the grid always nine boxes, or one box per shot? This file says one per shot, three across.
- [ ] Does CapCut show up in the share sheet for several videos? On iOS it matters less, since the project's album is in CapCut's picker. On Android, if it doesn't, creators pick the clips from the camera roll inside CapCut. To check on a phone.
- [ ] Is the name Shotlist settled?
- [ ] Is saying your plan a must for today, and can it be typed as well as spoken?
- [ ] On the camera view, are the boxes a 3 by 3 over the picture or a strip above the record button?
- [ ] Does TikTok show up in the iOS share sheet for one video? To check on a phone.
- [ ] Does Share video keep each take's sound, or go silent so a voice over can go on top?
