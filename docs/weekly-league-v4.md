# Weekly League V4 (internal preview, not provider activation)

The engine contract for #202 is separate from the currently configured V2 time
provider and the former V3 daily-score Dev preview. The new route is gated to the
internal Dev save. Public/current real ranking behavior, signing, Game Center
leaderboards, App Store, and canonical online rollout are untouched.

Five distinct, deterministic families and weighted tiers are announced Monday UTC.
One slot opens at 00:00 UTC each weekday Mon–Fri, all remain open through Sunday.
Each slot contributes its best unaided solved score, not a best-N or daily total;
unsolved = zero. One open attempt, including across calendar days; time is wall
elapsed plus the existing Undo penalty. Abandon consumes the admitted attempt.
Retry limits are 5 for the durable first-ever Asteroid entry week, then
4/3/2/1 for tiers 1–4/5–7/8–9/10. No paid assist or entry cost. A board is admitted
only if its deterministic generated candidate is distinct from prior boards for
that slot, valid, and matches the persisted board and reference. Local web practice
uses ordinary weekly slots only, has no rank, reward or Singular entry, and is
independent of native identity and purchases.

The 500-point Singular challenge is not an ordinary difficulty. It is concealed
until five genuine Cosmic completions on the same Singularity occurrence. Bounded
Water Jugs or extended Hanoi generated boards require 2–3 times both exact optimal
moves and deterministic reference work of a generated Cosmic comparison. Comparison generation is limited to 32 tries; the first valid Cosmic
comparator is retained. Candidate generation permits up to 128 deterministic attempts
(usually far fewer); both exact shortest-move and reference-work bands must hold.
Failure to find a suitable board is unavailable, never an ordinary Cosmic fallback.
An independent SplitMix64 and shortest-path state-graph model checked 1,024 seeds per
family: the old 32-candidate search missed Water Jugs 10/510 and Hanoi 219;
128 found calibrated candidates in all 2,048 modeled cases (maximum tested successful
attempts: 36 Jugs, 46 Hanoi). This is independent model evidence, not Swift execution or
human solve-time calibration. The Swift regression covers seeds 1–32 plus 219 and 510
for both families, with explicit seed diagnostics and the genuine validator/reference trace.
The static timed-board accent is decorative only. Human time calibration remains
unproven; the reference is deterministic estimated work, not measured player time.

Verified closed-occurrence settlement is prepared as a pure V4 reducer. It requires
an exact dedicated V4 provider board, actual identity, UTC occurrence bounds, fresh
trusted observation, complete unique cohort entries with the correct V4 context,
and the exact confirmed player's points. Equal scores share rank. No rank is
fabricated when evidence is absent. Movement uses existing relative floor bands.
Singularity ranks 1/2–3/4–10 get the highest-only dated Crown/Halo/Orbit trophy
and +100/+50/+20 Vault Photons respectively, in addition to the normal weekly
reward. Counts qualify cumulatively; the first Crown unlock state is stored.
A repeat cannot settle the same occurrence twice. The pure settlement pair applies the reward to Vault and changes Core capacity prospectively. The resulting state and wallet pair must be committed together in one canonical CAS. Dated Hall of Fame trophies, cumulative counts, permanent milestone badges and the animated Crowned Singularity sky are projected solely from verified receipts; not a separate writable grant.

The dormant native authority wires V4 admission, resume, board mutations, abandon,
trusted UTC closing, a persistent first-ever entry receipt and absolute score statements
through the same canonical acknowledged writer/CAS journal. The score mirror uses the
actual GameKit instance for the exact loaded occurrence, higher-is-better only; reads
actual closed provider rows in pages of at most 100 ranks, verifies the same player and
population after paging, and computes ties by greater scores instead of native arbitrary
tie ordering. The internal implementation bounds a complete proof to 10,000 real
participants. Larger or incomplete/unstable cohorts hold instead of synthesizing a
population or placement; scalable proof acquisition is required before wider rollout.
The account retains only its own score/rank/population receipt; opponent IDs are transient.
After Apple's retention plus one-day grace, a repeated successful lookup of a genuine later
previous occurrence can settle a no-contest receipt without rank, reward or movement for
the unverified played week; only subsequent empty weeks affect inactivity. Failures, missing
or ambiguous evidence never establish expiry.

Not yet enabled: actual dedicated V4 higher-is-better Game Center configuration and
authenticated runtime rollout; the map defaults absent, and old time boards cannot serve
as V4. These require separate verified configuration, true provider evidence
and signed-device acceptance. Dev and web cannot mint a real trophy/reward.
The native unit fixture passes actual generated completed slots through the closed-evidence reducer, loads the resulting isolated Dev save, selects the earned sky through the real Sky policy, and checks the normal player save remains locked and uncredited. No production code accepts test proof. No synthetic placement or old time board is a substitute. No public deployment.


Official API references for the provider adapter:
- [GameKit paged leaderboard entries](https://developer.apple.com/documentation/gamekit/gkleaderboard/loadentries(for:timescope:range:completionhandler:)) (100-rank range, reported actual total player count).
- [Recurring leaderboards](https://developer.apple.com/documentation/gamekit/creating-recurring-leaderboards) and [previous occurrence](https://developer.apple.com/documentation/gamekit/gkleaderboard/loadpreviousoccurrence(completionhandler:)) (exact occurrence verification and retention; the later occurrence must genuinely be available).

### League presentation

The expanded display ladder is Asteroid, Comet, Moon, Planet, Protostar, Hypergiant, Supernova, Pulsar, Quasar and Singularity. Raw IDs 6 and 5 remain exactly the former level-7 Pulsar and level-8 Magnetar respectively; only display names/art change. Frozen classic ordering and all provider identifiers are unchanged. Existing Game Center metadata is not updated remotely by this UI change.

Native weekly play shows a separate gold pentagon of five weekday slots with the actual score at its centre. Inspecting a planet does not open or spend an attempt; the selected detail uses the actual ledger's cap and remaining pips, exact reference stopwatch, and the existing open/resume/abandon path. Only the actual crossedEventHorizon gate exposes slot six. Older native practice retains its real single daily round and rules without inventing five scores. Web uses the same layout for its independent five-slot local practice, where every practice tier is freely selectable and no ranking, promotion, reward or Singular challenge is represented.

All weekly UTC occurrence keys, release dates and eligibility are unchanged. Display uses the boundary instant formatted in the player's current local timezone, including weekday/date/time and DST. The notch week ring is only a visual readout; tapping it reveals the exact local closing instant. Legacy local practice still uses its actual existing civil-day boundary. No visual control bypasses the existing route admission, score settlement or feature flags. Large accessibility text uses a list, and navigation/inspection is silent and respects reduced motion.

Verification plan: screenshot comparison at matching narrow phone, wide iPad, accessibility text, and web 320/390px; native tour covers genuine rank inspection and return-to-current, weekly selected slot/real retry and no pre-gate Event Horizon, browser tests cover actual practice admission, UTC rollover with local display in UTC, IST and DST zones, and no real rewards/Photon changes. Historical captures: simulator tour 51963091089 artifact 17925133965 and browser run 52010634222 artifact 17937375861. The owner-approved illustration is a design target, not a gameplay screenshot. The current source still requires exact hosted WASM/browser and signed native screenshot validation; neither an old binary nor a mock substitutes for that proof.
