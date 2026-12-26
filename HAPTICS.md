# Haptics

Sound effects accompany the same semantic events through an independently enabled, throttled iOS service. See [SOUND.md](SOUND.md); turning off haptics does not disable sound.

The reference for every vibration in Logiverse: what happened, what it feels like, and why. Code names a **semantic event** (`.place`, `.lineComplete`, `.solved`), never a vibration, so the design lives in one place and new features pick from it rather than inventing their own buzz.

- **Vocabulary and design:** `PuzzleCore/Sources/PuzzleCore/Haptics.swift` (`HapticEvent`, `HapticSpec`, `HapticGate`). It is platform-neutral, so the Android port maps the same events.
- **iOS service:** `ios/PuzzleUniverse/Haptics/`. `Haptics.shared.play(.event)` is the only way app code asks for a vibration, and `stop(.event)` ends a long one early. `SystemHapticPlayer` is the only file that touches UIKit feedback generators or Core Haptics.
- **watchOS service:** `ios/LogiverseWatch/Haptics/`, see *Apple Watch*.
- **Guard:** `tools/haptics.test.mjs` (runs in CI) fails if any other file calls a platform haptic API, if an event is missing from this document, or if this document's *Status* column is out of date.

## Principles

They follow Apple's [Playing haptics](https://developer.apple.com/design/human-interface-guidelines/playing-haptics): use system patterns for their documented meanings, use them consistently, match the animation, don't overuse them and make them optional.

1. **Feel follows meaning.** Frequent touches are faint; rare moments carry the weight. A player taps hundreds of times per puzzle and solves once.
2. **One action, one vibration.** When a move produces several events (a placement that completes a row), the model plays only the strongest: `Haptics.play(strongestOf:)`. When a solve earns several rewards, only the rarest is felt (`HapticEvent.celebrationOrder`).
3. **Never buzz.** Each event has a repeat limit, and stronger events briefly shield themselves from weaker ones, so a fast drag or the tap that solves a puzzle never muddies what follows. A drag stroke warns about a broken rule once.
4. **System primitives first.** UIKit's selection, impact and notification feedback feel native. Custom Core Haptics patterns are only for moments a primitive can't express, and each has a primitive fallback.
5. **A haptic keeps time with its animation.** Where something moves on screen, the pattern is read off the same timeline (`FlightPath`, `MeteorShower`), and it ends when the player skips or leaves.
6. **Judge where the player stops, not where they pass.** On boards where a tap steps a cell through its values, a value on the way to another is never called a mistake.
7. **Haptics confirm; they don't inform alone.** Everything a haptic tells the player is also visible on screen (and to VoiceOver). Rule feedback (`conflict`, `lineComplete`) only plays when *Highlight rule conflicts* is on, and never compares against the solution.

## Tiers

| Tier | Meaning | Events |
| --- | --- | --- |
| ambient | Constant, tiny confirmations of touch | `select`, `mark`, `paint`, `toggle`, `countdownTick`, `clockTick` |
| feedback | The result of a deliberate action | `place`, `clear`, `undo`, `hint`, `confirm`, `destructive`, `move` |
| signal | Something the player should notice | `conflict`, `lineComplete`, `checkClean`, `mistakesRemoved`, `reward`, `stuck`, `countdownGo`, `relegated`, `launch`, `voyage`, `gather`, `arrive` |
| celebration | Rare moments worth feeling | `solved`, `personalBest`, `streakExtended`, `unlock`, `promoted`, `arriveGrand`, `promotedGrand`, `packFinished`, `tierReward`, `milestone`, `meteorShower`, `fullClear`, `tierRewardGroup`, `fullClearGroup` |

A higher tier wins when several fire together and shields lower tiers for its *hold* time.

## The vocabulary

Exact intensities, timings, repeat limits and holds are in `HapticSpec.of(_:)`.

### On the board

| Event | Pattern (iOS) | When | Why this one | Status |
| --- | --- | --- | --- | --- |
| `select` | selection tick | Focus moves to another cell of a number grid, or a peg, a disc or a jug is picked up; a reward is chosen in the sky, by tapping it or by a counter that flies to it | Apple's pattern for a value changing. Tapping what is already in focus changes nothing, so it plays nothing | Used: `GameModel.tap`, `SkyView` |
| `place` | rigid impact, 0.6 | A value is written into a cell; a nonogram, maze or shape-fit cell is filled by a tap or as the first cell of a stroke; a map region is painted; a queen, a bulb, a sun or a shade is placed | A small hard tile landing | Used: `GameModel.apply` |
| `clear` | soft impact, 0.5 | A value is removed (erase, tap off, cycle to empty, a stroke that starts by erasing) | The same tile lifted: softer than placing it | Used: `GameModel.apply` |
| `mark` | soft impact, 0.35 | A pencil note toggles; a nonogram cell, an Eight Queens square or a Light Up cell is crossed out; a Lone Numbers cell is circled as kept | A note is lighter than a commitment | Used: `GameModel.enter`, `GameModel.apply` |
| `paint` | light impact, 0.4, at most every 30 ms | Each further cell a nonogram, maze or shape-fit stroke is dragged over | Even ticks under a moving finger; the first cell already landed as `place`, `mark` or `clear` | Used: `GameModel.paint` |
| `undo` | soft impact, 0.6 | A move is taken back | Kin to `clear`, a touch firmer because it's a button | Used: `GameModel.undo` |
| `move` | firm tap then a softer one, 80 ms apart (fallback: rigid impact) | A peg jumps and takes another, a pit's seeds are sown, a disc is moved or a jug is poured | Lift, then land | Used: `GameModel.makeMove` |
| `conflict` | warning notification | The move broke a rule (a repeat, a branch in a maze path, queens that attack each other, a cage with the wrong total and so on). Also when *Check* finds something wrong and offers to take it out (this one plays whatever the conflict setting). In a drag, once per stroke. Where a tap steps through values (Binary Puzzle, Eight Queens, Light Up, Lone Numbers), a broken rule is felt only when the cell is left on that value for 0.35 s, and not at all if the game is paused or left first | Apple's warning. Crossing out an attacked square passes through a queen, which is no mistake | Used: `GameModel.apply`, `GameModel.check` |
| `lineComplete` | two rising taps (fallback: medium impact) | A row, column, box, region, cage or diagonal is full and valid; a nonogram line matches its clue; a shape-fit piece is whole; an Eight Queens row or column holds its one safe queen. A line that only comes back as a wrong value is stepped away doesn't count. Mazes have no lines | A small step up: the first half of a crescendo that `solved` finishes | Used: `GameModel.apply` |
| `stuck` | two soft taps falling away (fallback: soft impact) | A move leaves nothing to do and the puzzle isn't solved. Plays whatever the conflict setting, because the board says so in words too | The opposite of `lineComplete`, and no error: undo is one tap away | Used: `GameModel.makeMove` |

### Help and tools

| Event | Pattern (iOS) | When | Why this one | Status |
| --- | --- | --- | --- | --- |
| `hint` | two soft-to-bright taps (fallback: medium impact) | A hint shows, and again when it opens further to name the rule. A free player's ad before it plays nothing | An idea dawning, not a move made | Used: `GameModel.hint` |
| `checkClean` | success notification | *Check* found no mistakes (move puzzles: the position can still be finished) | Apple's success: the task the player asked for came back well | Used: `GameModel.check` |
| `mistakesRemoved` | error notification | The player accepted *Check*'s offer and the wrong entries were removed (move puzzles: stepped back to a position that can be finished). Leaving them plays nothing | Apple's error: the player's board just changed | Used: `GameModel.takeBackMistakes` |
| `toggle` | selection tick | Notes, fill or cross, choosing a shape-fit piece or a map colour, pause and resume, turning haptics on, choosing a sky | One choice of a few, as a system picker feels | Used: `GameModel`, `SettingsView`, `SkyPicker` |
| `destructive` | heavy impact, 0.8 | Restart puzzle; reset all progress | Something with weight comes down. Apple's warning would say the app objects | Used: `GameModel.restart`, `SettingsView` |

### Opening, timing and buying

| Event | Pattern (iOS) | When | Why this one | Status |
| --- | --- | --- | --- | --- |
| `confirm` | medium impact, 0.7 | A puzzle opens, from anywhere: a daily planet, an Archive day, *Continue*, a difficulty, a pack level, an Expedition site, a league board, or *Next* on the completion screen. A route behind a lock opens what unlocks it instead, with no haptic | The one push that commits to something | Used: `GameStack` |
| `countdownTick` | soft impact, 0.25: softer than any gameplay touch | Each second of the 10-second countdown before a multiplayer round. Solo games have no countdown | Something to count along with | Used: `GameModel.startCountdown` |
| `countdownGo` | one sharp full tap with a short tail (fallback and Reduce Motion: rigid impact, 1.0) | A timed round begins and its board opens: the countdown ends, or *Start* is tapped on a league try | A starting gun. From here the clock counts | Used: `GameModel.startCountdown`, `GameModel.startLeagueTry` |
| `clockTick` | soft impact, 0.2: the faintest event | Each second of a running game clock, solo, league or multiplayer. Silent before the first move, while paused, after the solve and with the app in the background. Solo ticks make no sound | Presence, never pressure | Used: `GameModel.secondPassed` |
| `reward` | three quick sparkles (fallback and Reduce Motion: light impact) | A pack, Logiverse Odyssey or Logiverse Infinity is bought. A cancelled, pending or failed purchase plays nothing: the system's sheet or the page says what happened | Coins, not a trophy: buying is never celebrated like playing well | Used: `Purchases.buy` |

### Celebrations

They are one family, listed from the most everyday to the rarest. Each solve opens with the same **crescendo** (three rising taps and a warm swell, about half a second); what follows says what else was earned, and grows with how rare it is. Only the two that begin with a dying star open differently. Each plays instead of `solved`, never after it, and only the rarest of a solve plays. All of them end when the completion screen is closed, and with Reduce Motion each is a single success notification.

| Event | Pattern (iOS) | When | Why this one | Status |
| --- | --- | --- | --- | --- |
| `solved` | the crescendo, 0.5 s | The puzzle is solved | The end of a climb | Used: `GameModel.commit` |
| `personalBest` | crescendo, then two bright sparkles, 0.7 s | A clean solve sets a new best time | A glint on top | Used: `GameModel.commit` |
| `streakExtended` | crescendo, then a warm double heartbeat, 0.8 s | The solve earns the day's streak star (its five Lunar challenges). It also opens Solar, which the flight on Today celebrates next | The streak is alive | Used: `GameModel.commit` |
| `unlock` | crescendo, then a latch that gives and a door that swings open, 1.1 s | A later daily level is cleared and opens the next; an Expedition solve charts the route to a star system the player can enter (without Odyssey a paid system stays closed, so charting it is an ordinary solve); a solve earns an achievement; a streak key opens a pack level | Something opens | Used: `GameModel.commit`, `PackUnlockPanel` |
| `promoted` | four taps climbing in strength and brightness, then a warm swell, 0.6 s | A league week moved the player up to Comet, Moon, Planet or Protostar. Plays as the promotion flight arrives on the new league's body (or the player taps to skip to it); the flight then waits there until tapped. If *Onward* was tapped before take-off, it plays then instead. At most once a week | A climb, and the top of it | Used: `LeagueView.arrival` |
| `promotedGrand` | `promoted` climbing two steps higher, then a swell with a second crest, 1.2 s | The same, up to Hypergiant or any league above it, whose flights are grander | The climb goes on as the leagues get rarer | Used: `LeagueView.arrival` |
| `packFinished` | crescendo, then the same again a step higher: a fanfare, 1.3 s | The last unsolved level of a World collection, or the last site on a planet | Twelve solves summed up in two | Used: `GameModel.commit` |
| `tierReward` | crescendo, then a glow that swells and fades with no taps in it, 1.7 s | The third daily level of a day: a Nebula | A cloud has no edges | Used: `GameModel.commit` |
| `milestone` | crescendo, then three double heartbeats growing into a long swell, 2 s | A Voyage completes and awards its Vault Photons; or the streak reaches 30, 100 or 365 days (at 7 the meteor shower leads) | The star's heartbeat, grown | Used: `GameModel.commit` |
| `meteorShower` | crescendo, then a crisp tick as each meteor crosses the screen, 2.5 s | Seven streak stars in a row join into a constellation | The shower on screen, felt. Both read `MeteorShower` | Used: `GameModel.commit` |
| `fullClear` | taps that crowd together, a held breath, then a blast with a long tail, 1.9 s | All five daily levels in a day: a Supernova | A star falls in on itself and explodes | Used: `GameModel.commit` |
| `tierRewardGroup` | crescendo, then seven taps winding in ever faster into a swell, 2.5 s | Seven Nebulae in a row: a Galaxy | One tap for each Nebula, spiralling in | Used: `GameModel.commit` |
| `fullClearGroup` | the Supernova, then seven bright sparks and one last blast, 2.9 s | Seven Supernovae in a row: a Superbubble | One spark for each Supernova. The rarest solve there is | Used: `GameModel.commit` |

### Flights and leagues

A flight's haptic lasts as long as the flight and is built from `FlightPath`, so the two can't drift apart. Skipping cuts it short and lands at once. Higher steps fly grander (`FlightGrandeur`) and land with the grander event; a league promotion waits on its arrival until the player taps.

| Event | Pattern (iOS) | When | Why this one | Status |
| --- | --- | --- | --- | --- |
| `launch` | a tap at lift-off, a rumble as strong as the stars are fast, a bump as the old body sweeps past, then quiet before the arrival, 2 s (fallback and Reduce Motion: soft impact) | The view flies from one body to the next: back on Today or an Archive day after clearing a daily level, or on League when a week ends in promotion, after the first time there | Lift-off, travel, arrival, as seen | Used: `DailyLadder`, `LeagueView.fly` |
| `voyage` | `launch`, slower: a tap, a swell as the screen tips back into space, the rumble, a bump as it vanishes into the distance, then quiet before the arrival, 3.2 s (fallback and Reduce Motion: soft impact) | The first flight to each daily level, to all five gathered, or to each league, and the first new Traverse or Voyage in the active Cosmos: the whole screen flies into space and the next flies back in | The bigger journey, felt as one | Used: `DailyLadder`, `LeagueView.fly`, `ExpeditionView` |
| `gather` | a tap at lift-off, a swell as the four other bodies come out and a beat for each as they circle, 2 s (fallback and Reduce Motion: soft impact) | The last daily level is cleared, so there is nowhere further to fly: all five bodies come together (after the first time, which is a `voyage`) | A gathering, not a journey | Used: `DailyLadder` |
| `arrive` | a deep thud that settles (fallback: heavy impact; Reduce Motion: medium impact) | A flight to Solar or Stellar lands, by itself or because the player tapped to skip | Touchdown | Used: `DailyLadder` |
| `arriveGrand` | a deep thud, a swell and a second, wider one, 1.2 s | A flight to Galactic or Cosmic, or the gathering of all five, or an advanced Odyssey flight, lands | The arrival rolls on, higher up | Used: `DailyLadder`, `ExpeditionView` |
| `relegated` | two soft taps sinking away (fallback: soft impact) | A league week dropped the player, on their tap on *Onward*. Staying in a league plays nothing | Gentler than a warning: it's news, not a mistake | Used: `LeagueView.acknowledge` |

## Where nothing plays, and why

Silence is a decision too. These play nothing:

- **Navigation:** opening the app from a widget or the Live Activity, switching tabs or tapping the current one, opening or closing a sheet, page, planet, Settings, the sky, the Expedition map, *How to play*, the Infinity or Odyssey page or a purchase sheet; looking at another daily level; changing months or views in the Archive; putting *Continue* away. Apple's own tab bars and pages are silent.
- **Moving the view:** scrolling, panning, zooming, looking around the sky, the ship travelling to a planet.
- **Dead taps:** a given cell, an empty pit, a move that isn't allowed, Undo with nothing to undo. The board not changing says it.
- **System controls:** switches, pickers and sliders already play Apple's own feedback. Only turning *Haptic feedback* on adds a `toggle`.
- **Anything the player didn't touch:** ads, autosave, a freeze covering a missed day, tokens refilling, a week settling, an achievement for coming back after 30 days (its banner is enough). A flight is the exception: it fills the screen.
- **Widgets and the Live Activity:** they only show; nothing on them is pressed or plays.
- **Dev controls**, except dev mode's list of haptics.

## Settings and accessibility

- **Haptic feedback** (Settings) turns every event off.
- **System Haptics** (iOS Settings › Sounds & Haptics) governs UIKit feedback. Apps can't read that switch, and we found nothing from Apple on whether it covers Core Haptics, so custom patterns may still play with it off; the app's own switch always works.
- **Reduce Motion** swaps each celebration for a single success notification, and a flight for a soft tap and a landing, to match the cross-fade on screen.
- **Hardware without a haptic engine** (most iPads) plays nothing and never errors.
- **Highlight rule conflicts** off means no `conflict` or `lineComplete`: rule feedback follows the player's choice to see it.

## Adding or changing haptics

Every new or changed interaction needs a haptic decision, even if the decision is "none".

1. **Name what happened, in game terms.** Find the event above that means the same thing. Most new features reuse one: a new puzzle type places, clears and completes lines like the others; a shop purchase is a `reward`; a new planet is an `unlock`.
2. **Only if nothing fits, add an event.** Add a case to `HapticEvent` with a doc comment, give it a tier and a `HapticSpec`, add a row here with its reason, add it to `testRawValuesAreStable`, and choose its Watch haptic (the compiler asks). Reuse existing patterns before designing new ones. Keep custom patterns to about half a second unless they are a celebration or follow an animation.
3. **A new celebration** goes through `HapticSpec.celebration(_:)`, opens with the crescendo, takes its place in `celebrationOrder`, and is a candidate in `GameModel.commit`. Never play one beside another.
4. **A haptic for an animation** reads the animation's own timeline from PuzzleCore, and whoever ends the animation early calls `Haptics.stop(_:)`.
5. **Play it from the model or the view action**, never inside a view body: `haptics.play(.event)` in `GameModel` (so tests can record it) or `Haptics.shared.play(.event)` in a button action. If the action can produce several events, collect them and call `play(strongestOf:)`.
6. **Choose "none" on purpose**, by the list above.
7. **Revisit the vocabulary when gameplay changes.** If a change makes a moment rarer or more frequent, its tier or its place in `celebrationOrder` may need to move. Update *Status* when an event starts or stops being used.
8. **Test it.** Add the expected events to `GameHapticsTests` (it records events instead of vibrating), and try it on a real iPhone: the simulator has no haptics.

## Android mapping

The port should keep the same events and tiers and use the same `HapticGate` rules. Suggested mapping:

| iOS pattern | Android |
| --- | --- |
| selection | `HapticFeedbackConstants.CLOCK_TICK` (or `SEGMENT_TICK` on API 34+) |
| impact light / soft | `VibrationEffect.Composition.PRIMITIVE_LOW_TICK` or `PRIMITIVE_TICK`, scaled by intensity |
| impact medium / rigid | `PRIMITIVE_CLICK`, scaled by intensity |
| impact heavy | `PRIMITIVE_THUD` |
| notification success | `HapticFeedbackConstants.CONFIRM` |
| notification warning / error | `HapticFeedbackConstants.REJECT` |
| custom | A `VibrationEffect.Composition` of clicks and ticks at the same delays; a continuous pulse becomes `PRIMITIVE_SPIN` or a short amplitude waveform |

Fall back to the primitive pattern when `Vibrator.areAllPrimitivesSupported` is false.

## Checking on a real device

The simulator plays no haptics, so after a haptics change, try on an iPhone 8 or newer. In internal TestFlight builds, **🧪 Dev › Feel every haptic** plays each one, and **Space flights** and **Replay a promotion flight** show the flights with theirs.

- Tapping cells, placing digits and toggling notes feel light and distinct from each other.
- A nonogram tap lands and a fast drag ticks evenly without a continuous buzz. Maze draws play one paint (or conflict) event per accepted grouped swipe; a drawn edge tap plays clear. Empty taps, retraces, wall-only or cancelled gestures are silent. A solved swipe plays only its celebration.
- Crossing out a square that a queen attacks never warns; leaving a queen there does.
- Completing a row, column or box gives a rising double tap.
- A peg jump or a sowing feels like a lift and a landing; a move that leaves nothing to do falls away softly.
- A league *Start* is one sharp tap. After a solo game's first move, a very faint tick each second stops on pause.
- An ordinary solve is short; a pack, a Nebula and a Supernova each feel bigger and unlike each other. There is no stray tap after any of them, and closing the screen ends them.
- A flight builds, passes and goes quiet before it lands. Skipping lands at once.
- With Reduce Motion on, a solve is a single success tap. With *Haptic feedback* off, nothing plays.

## Apple Watch

The Watch boards (Tiny Latin Square, Binary Puzzle, Magic Square and Five Queens) use the same events. The Watch has no custom patterns, so `WatchHaptics` maps each event to the system haptic whose documented meaning fits:

| Watch haptic | Events | Why |
| --- | --- | --- |
| click | placing, clearing, crossing out, undo, turning haptics on, each second of a running clock | Small steps |
| up | a finished line | A step up, clearly short of the solve |
| retry | a broken rule | Not right, and easy to put right; *failure* is too harsh for a move |
| success | the solve | Done |
| start | a new puzzle | An activity began |
| stop | replacing an unfinished puzzle | The one under way ended |

- **Verdicts wait for the player to stop.** Taps and the Digital Crown both step a cell through up to nine values. Each step clicks; a broken rule or a finished line is felt 0.35 s after the last one. A solve is felt at once.
- **A running clock clicks once a second**, only while the board is on screen and the clock counts.
- **The crown clicks by itself**, with the system's own detents, so turning it adds no `place` or `clear` on top.
- Menus, rules, saving and resuming don't vibrate. The on-watch switch silences feedback and the crown's detents together.

The replayable World collection archive menu is silent navigation. Existing confirm, reward, unlock, and packFinished events apply; token payment controls use the same confirmation haptic on accepted entry.

Mock Photon packs use the existing `reward` event once after durable receipt credit. A manual refill uses `confirm` once when any reserve transfers; unsuccessful and zero-amount transfers are silent. Neither applies to League.


## Progression anticipation

The shared FlightGrandeur scales difficulty (Lunar to Cosmic), league (Asteroid
to Singularity), first charted Traverse and Voyage milestones. Flight launch,
voyage and gather patterns retime to the same visual phase, and arrival and
solve celebrations scale their existing semantic patterns (never above their
original maximum). Normal board input, costs, timing, and event priority are
unchanged. The largest earned celebration still plays alone. First travel to
a charted system in an active generated Cosmos and beginning the next Voyage
use the existing voyage/arrival events; ordinary map browsing and historical
Cosmos browsing are silent. A skipped flight stops its departure; an obsolete
flight or inactive app stops the associated departure or arrival immediately.
Reduce Motion keeps the original reduced haptic and a short cross-fade.

Friend play reuses the game's events: a board command plays the input event it would in a solo game, a live race counts down with `countdownTick` and `countdownGo` and ticks with `clockTick`, a turn race plays `countdownGo` on Start and `solved` at the end, sending a puzzle or a hint plays `confirm`, and a SharePlay group solve plays the input events and `solved`. Nothing plays when another player's move arrives.

League carousel browsing, tier-rule inspection, selecting a weekly orbit planet and viewing the local deadline are navigation only: no haptic. Opening/starting, resuming, abandoning and real settlement retain their existing semantic events.
