# EGO STRIKERS: Roblox starter project

The EGO STRIKERS prototype, built from the game design document in phases:

- **Phase 1 (Sprint 001, "Football Foundation"):** one pitch, one ball, and the core football
  actions, all decided by the server.
- **Phase 2 ("Matchmaking and rejoin handling"):** a cross-server match queue, private match
  servers, and rejoining a match after a disconnect.
  See [Phase 2](#phase-2-matchmaking-and-rejoin-handling).
- **Phase 3 ("Abilities and EGO Awakening"):** ability loadouts, six abilities, the EGO meter
  and three Awakening ultimates. See [Phase 3](#phase-3-abilities-and-ego-awakening).
- **Phase 4 ("Progression and data saving"):** saved profiles, XP and levels, coins, ability
  unlocks, a shirt number and signature colour, career stats, match rewards and leaderboards.
  See [Phase 4](#phase-4-progression-and-data-saving).
- **Phase 5 ("Animations, sound, VFX and UI"):** action animations, a sound system, particle
  effects and camera shake, a match feed, a results screen and a settings menu.
  See [Phase 5](#phase-5-animations-sound-vfx-and-ui).
- **Phase 6 ("Anti-exploit, optimization and testing"):** server movement checks, removal of
  clients that spam invalid requests, performance monitoring and automatic effect reduction,
  unit tests, and a testing guide. See [Phase 6](#phase-6-anti-exploit-optimization-and-testing)
  and [TESTING.md](TESTING.md).

The project is managed with [Rojo](https://rojo.space): the Luau source lives in `src/`, and
Rojo syncs it into Studio.

> **Status: written, not yet run.** No phase has been opened in Studio or checked with
> selene or luau-lsp. Treat the first Play session as the real test, and use the checklists
> below.

## What's in it

| Area | Done in this sprint |
|---|---|
| Arena | A pitch a little larger than a real one by default (400 × 260 studs, about 112 × 73 m); see [Pitch size](#pitch-size). It has markings, rebound walls, invisible ball barriers and two goals with nets. Built at startup by `StadiumService`. |
| Ball | A server-owned physics ball with three states: free (rolls with drag), held (dribbling) and dead (after a goal). One owner at a time. |
| Dribbling | The ball stays in front of the carrier's feet and runs further ahead at speed. The carrier sees a local copy of the ball, so dribbling has no lag. |
| Passing | Aim with the camera. The server picks the teammate inside a 45° cone and leads the pass to where they are running. With no teammate in the cone, the ball goes along the aim. |
| Shooting | Hold to charge, release to shoot. The server times the charge itself. Charging past the sweet spot (85%) adds power but also spread and height, so a full charge is not always the best shot. Looking up or down with the camera changes the height. |
| Tackling | A lunge plus a server check of range and facing. A clean tackle knocks the ball loose towards you and slows the carrier briefly. A missed tackle slows you instead, and tackles have a cooldown. |
| Sprint | Hold to sprint, which uses stamina. The server sets every walk speed. Dribbling and recovering from a tackle slow you down. |
| Match | Blue and Red teams (up to 11 each) in a 4-4-2. The last slot is the goalkeeper, with their own rules (see [Goalkeepers](#goalkeepers)). A 5-second countdown, a 5-minute clock that pauses after goals, a kickoff for the team that conceded, a results screen, then the next match. |
| Goals | Checked on the server: the whole ball must cross the line between the posts and under the bar. The ball is marked dead in the same frame, so a goal can't count twice. The game credits scorer, assist and own goals. |
| HUD | Score, timer and phase at the top. Countdown and goal banners. Stamina bar, shot-charge bar with a sweet-spot marker, and a locked EGO bar. Touch buttons that dim when an action isn't available. Key hints on PC. |
| Camera | Over-the-shoulder follow camera (drag or right mouse to rotate, zoom 9 to 26), an optional ball cam, and a short orbit of the goal after a score. |
| Anti-exploit | Rate limits on every remote. Clients only send an action and an aim direction. The server checks possession, range, cooldowns and match phase before anything happens. |


## Run it

1. Install Rojo 7.7 or later, plus the Rojo plugin in Studio. Using
   [Rokit](https://github.com/rojo-rbx/rokit) is the easiest way: run `rokit add rojo-rbx/rojo`.
2. From this folder, either:
   - **live sync:** run `rojo serve`, open a blank Baseplate in Studio, and click **Connect**
     in the Rojo plugin; or
   - **build a place file:** run `rojo build -o EgoStrikers.rbxlx` and open that file in
     Studio.
3. Delete the default `Baseplate` part and the default `SpawnLocation` if your template has
   them. The arena builds itself.
4. Press **Play** to test alone (`GameConfig.MinPlayersToStart = 1`, so the match starts with
   one player). For the two-player test, open **Test → Clients and Servers**, pick 2 players,
   and click **Start**.

### Without Rojo

`python3 tools/build_place.py` writes `EgoStrikers.rbxlx` from the same project file, using
only Python. Open that file in Studio and press Play. It is a one-way build: after editing the
source, run it again and reopen the file. Rojo's live sync is better for day-to-day work.

## Controls

| Action | PC | Gamepad | Touch |
|---|---|---|---|
| Move | WASD | Left stick | Thumbstick (left) |
| Camera | Right mouse drag, scroll to zoom | Right stick | Drag the screen |
| Shoot (hold to charge) | Left mouse or F | R2 | SHOOT |
| Pass | E | X | PASS |
| Tackle | R | B | TACKLE |
| Goalkeeper in own box: dive | R | B | DIVE |
| Goalkeeper holding the ball: throw / punt | E / Left mouse or F | X / R2 | THROW / PUNT |
| Sprint | Hold Left Shift | L2 | SPRINT (toggle) |
| Jump | Space | A | JUMP |
| Header (ball in the air by your head) | Left mouse or F (at goal) / E (to a teammate) | R2 / X | SHOOT / PASS |
| Ball cam | C | Y | BALL CAM |
| Ability slots 1-4 | Q / Z / X / V | L1 / R1 / D-pad left / D-pad right | Ability tiles |
| EGO Awakening | G | R3 | EGO tile |
| Loadout menu | L | Back / Select | LOADOUT |
| Profile, shop and rankings | P | D-pad up | PROFILE |
| Settings | O | (none) | SETTINGS |
| Find match / cancel / rejoin (lobby servers) | M | (none) | FIND MATCH |
| Stats overlay (FPS, ping, server step) | K | (none) | (none) |
| Show or hide the radar | N | (none) | (none) |

Jump height is 7.2 studs (`CharacterJumpHeight` in `default.project.json`). On touch screens
Roblox's own jump button is hidden and a JUMP button sits with the other controls.
Shift lock is off because Left Shift is sprint.

## Phase 2: matchmaking and rejoin handling

### One place, three server roles

The same place file runs every kind of server. `MatchmakingService` decides the role at
startup:

| Role | When | What happens |
|---|---|---|
| **Lobby** | A public server | The pitch is a permanent warm-up (practice goals, no rewards). Players press FIND MATCH to queue. |
| **Match** | A reserved server made by the matchmaker | Waits for its roster, plays one match, shows results, sends everyone back to the lobby. |
| **Standalone** | Studio, private (VIP) servers, or `MatchmakingConfig.Enabled = false` | The original behaviour: a match starts in this server once `GameConfig.MinPlayersToStart` players are present. |

**Studio is always Standalone**, because reserved servers and teleports do not work there.
Everything in this phase can only be tested in a published place with real clients; see
[TESTING.md](TESTING.md), section 7.

### How a match is made

1. A player presses FIND MATCH. Their lobby server adds them to a queue in MemoryStore, which
   every server of the experience shares.
2. One lobby server at a time holds a "leader" lock. Every 4 seconds it reads the queue,
   oldest first.
3. With 22 players queued it makes a full 11v11. If the longest-waiting player has waited 30
   seconds, it starts with whoever is there (at least 2, even numbers only, so anything from 1v1 to 10v10).
4. The leader reserves a private server, saves the roster (who, and which team) and gives each
   player an assignment. Players are split between the teams in queue order.
5. Each lobby server sees the assignments for its own players and teleports them.
6. The match server starts when the whole roster has arrived, or 30 seconds after the first
   arrival with whoever came.
7. After the results screen everyone is teleported back to a lobby server.

The numbers are in `MatchmakingConfig`. The grouping rule is `Matchmaker.pick`, a pure
function with unit tests.

### Rejoining

- A player's assignment lasts for the whole match. If they disconnect and come back to any
  lobby server, the button reads **REJOIN MATCH** and takes them back to the same server.
- On the match server they get the same team, their goals, assists and tackles back on the
  scoreboard, and their place in the rewards ledger (all kept by user id). So a rejoin cannot
  be used to switch teams or to be paid twice.
- Not restored: the EGO meter and ability cooldowns, which start again from zero.
- A player who would rather not go back presses **ABANDON**. They can queue again, and get no
  rewards for the match they left (rewards go to players on the pitch at full time).
- Pressing FIND MATCH while a match is still in progress takes the player back to that match
  instead of starting another.
- If everyone leaves a match server, the match is abandoned and its records are cleared.

### Failure handling

Every MemoryStore and teleport call is wrapped in `pcall`.

| Failure | Result |
|---|---|
| Queue cannot be reached | "Matchmaking is unavailable right now" and the player stays in the lobby |
| Lobby server crashes | Its players' queue entries expire after 45 seconds |
| Leader server crashes | Its lock expires after 15 seconds and another lobby server takes over |
| Teleport fails | The button changes to REJOIN MATCH so the player can try again |
| Match server cannot read its roster | Teams are balanced on arrival and the match starts after the arrival timeout |
| Someone not on the roster reaches a match server | They are sent back to the lobby |
| Waiting 10 minutes without a match | Removed from the queue with a message |

### Before you publish

- Set the place's **maximum players to 22** (Game Settings → Places → Configure). The pitch
  has 22 slots; anyone beyond that would be a spectator with no team.
- Teleports within one experience need no extra permission.
- Not built: parties (queue with friends), skill-based matching, region preference, and a
  penalty for abandoning. Teams are simply alternated in queue order.

## Phase 3: abilities and EGO Awakening

### Loadout

Each player equips four abilities and one ultimate from the loadout menu (L or the LOADOUT
button). The server checks every change:

| Slot | Accepts | Launch abilities |
|---|---|---|
| 1 | Movement | Lightning Dash, Quick Turn |
| 2 | Dribbling | Elastico |
| 3 | Shooting | Power Shot, Curve Shot |
| 4 | Vision or Defence | Field Vision |
| Ultimate | - | Predator Strike, Phantom Run, Iron Territory |

- Each ability has a Power cost, and a build can spend at most `MaxBuildPower` (10) in slots
  1 to 4. With only six launch abilities every combination fits; the budget starts to matter
  when stronger abilities are added.
- Swapping an ability puts that slot on a 3-second cooldown, so swapping can't reset a
  cooldown.
- You can't change your build while Awakened.
- Everyone starts with Quick Turn, Elastico, Power Shot, Field Vision and Predator Strike.
  Loadouts aren't saved yet (that's Phase 4).

### Abilities

| Ability | Needs ball | Cooldown / stamina | Effect |
|---|---|---|---|
| Lightning Dash | No | 6 s / 15 | Burst in your running direction; you keep the ball. |
| Quick Turn | No | 4 s / 8 | Snap to face your aim and burst; untackleable for 0.3 s. |
| Elastico | Yes | 7 s / 12 | Sidestep towards your aim side; untackleable for 0.55 s. A defender who tackles during it is wrong-footed for 1.1 s. Counts as a dribble if an opponent is within 9 studs. |
| Power Shot | Yes | 10 s / 10 | Instant 165-stud/s shot along your aim with almost no spread. Camera pitch sets the height. |
| Curve Shot | Yes | 10 s / 10 | Launches 14° wide of your aim, then bends back onto the aim line at the distance of the goal. It bends towards the middle of the pitch, like a winger's shot to the far post. |
| Field Vision | No | 12 s / 0 | For 5 s you see every player through walls (only on your screen), and your passes get a 70° cone, 15% more pace, and 6 extra studs of lead on runners. |

All numbers are in `src/shared/Config/AbilityConfig.luau`.

### EGO meter

The server fills the meter from validated events, and only while the match clock is running:

| Event | EGO | Cap per minute |
|---|---|---|
| Beat a defender while dribbling (they closed you down and are now behind you), or an Elastico next to one | +5 | 20 |
| A teammate collects your pass | +3 | 15 |
| Collect a pass or shot kicked by an opponent | +6 | 30 |
| Clean tackle | +5 | 25 |
| Shot reaches the goal mouth (net, post or bar) | +5 | 20 |
| Assist | +12 | - |
| Goal | +20 | - |

The caps stop farming, for example two teammates passing back and forth. The meter doesn't
fill during your own Awakening, and it resets at the start of each match.

### EGO Awakening

With a full meter, press G (or tap EGO) during play. The meter empties and you Awaken for
8 seconds: an aura and light that everyone sees, a ground ring, a camera kick and a banner.
Your equipped ultimate is active for the whole Awakening:

| Ultimate | Role | Effect |
|---|---|---|
| Predator Strike | Striker | Charged shots fly 30% faster with no spread, and you collect loose balls from 1.5 studs further. |
| Phantom Run | Winger | 35% faster, free sprinting, no slowdown while carrying, and you can't be tackled. |
| Iron Territory | Defender | Tackle range ×1.6 and a 0.35 s tackle cooldown. Opposing carriers within 12 studs move 20% slower (the ring shows the area). |

A goal or full time ends every Awakening.

### How it's built

- **AbilityService** (server) owns loadouts, cooldowns, ability effects, Awakening and the
  aura. BallService and PlayerService ask it for modifiers (shot speed and spread, pickup
  radius, tackle range and cooldown, tackle immunity, move speed, pass bonuses), so each
  effect lives in one place.
- **EgoService** (server) owns the meter, the gain table, the per-minute caps and the
  "only while Playing" rule. BallService reports pass, interception, dribble, tackle and
  shot-on-target events; MatchService reports goals and assists.
- **Movement is predicted.** Dash, Quick Turn and Elastico move your character on your own
  screen at once, because characters are client-owned in Roblox anyway. The server still
  checks the slot, cooldown, stamina and phase, and applies every gameplay effect (immunity,
  wrong-footing, EGO). A rejected request (rare, for example a cooldown race) means the move
  happened with no gameplay effect.
- **Shots are not predicted.** Power Shot and Curve Shot are server kicks (`KickFromCarrier`).
  The curve is a sideways acceleration applied by BallService every frame while the ball flies.
- **The client shows, the server decides.** AbilityController and the HUD read the
  replicated attributes (`Slot1..4`, `ReadyAt1..4`, `Ego`, `Awakened`, `AwakeningEndsAt`,
  `Ultimate`) to show cooldowns and grey out abilities, so the client doesn't send hopeless
  requests. VfxController draws every effect locally from `Fx` and `Awakening` events.
- **Sounds:** none yet; `VfxController` marks where to add them (`TODO(audio)`).

### Phase 3 test checklist

Run with **Clients and Servers** and 2 players, plus a solo Play session for the loadout.

- [ ] The ability tiles show TURN / ELASTICO / POWER / VISION with their keys, and the EGO tile shows 0%.
- [ ] Each ability goes on cooldown (the number counts down), costs stamina, and greys out without the ball or stamina it needs.
- [ ] Lightning Dash and Quick Turn move you at once; Quick Turn faces your aim.
- [ ] Elastico while being tackled: the tackle misses and the defender is slowed for about a second.
- [ ] Power Shot is much faster than a full charged shot, with a red trail and a shockwave.
- [ ] Curve Shot from a wing visibly bends back towards your aim, with a purple trail.
- [ ] Field Vision outlines the other player through walls, on your screen only, for 5 seconds.
- [ ] The loadout menu: equipping Lightning Dash replaces Quick Turn, the power total updates, the slot shows a 3-second cooldown, and the choice survives a respawn.
- [ ] EGO rises for: a pass the other player collects (if on your team), a clean tackle, a shot at goal, and a goal (+20). It doesn't rise in the warm-up or during the countdown.
- [ ] Passing back and forth stops giving EGO after the cap (5 passes in a minute).
- [ ] At 100% the bar pulses and "EGO FULL" shows. G Awakens: aura, ring, camera kick and banner on both screens, with an 8-second timer.
- [ ] Phantom Run: noticeably faster and can't be tackled. Iron Territory: tackles reach further and come back almost at once, and a carrier inside the ring slows down. Predator Strike: charged shots have no spread.
- [ ] Scoring during an Awakening ends it; a new match resets EGO and cooldowns.

## Phase 4: progression and data saving

### Saving needs a published place

DataStores do not work in an unpublished place. To test saving:

1. Publish the place to a **test** experience (not a live one).
2. In Studio, open **Game Settings → Security** and turn on **Enable Studio Access to API
   Services**.
3. Set `ProgressionConfig.Rewards.MinPlayersForRewards = 1` while you test alone, and set it
   back to 2 afterwards. With 2, a solo match pays nothing, which stops solo farming.

If the DataStore cannot be reached, the game still runs: the player gets a default profile,
the HUD shows "Progress is not saving", and that profile is never written, so it cannot
overwrite real data.

### What is saved

One DataStore key per player (`PlayerProfiles_v1` / `Player_<UserId>`) holds: total XP, coins,
purchased abilities, the loadout, shirt number, signature colour, owned colours, career stats
and the IDs of the last 20 rewarded matches. Level is worked out from total XP, not stored.

### How data is kept safe

- **Session lock.** On join, the server claims the key with `UpdateAsync` and writes a lock
  with its own session ID. Another server cannot load the same profile until the lock is
  released or 5 minutes pass without a refresh. If the lock is held elsewhere after 4 tries,
  the player is kicked with a "try again" message instead of playing on stale data.
- **Saves only while the lock is ours.** Every save is an `UpdateAsync` that checks the lock
  first. Saves happen every 60 seconds, after match rewards and purchases, when the player
  leaves (which also releases the lock) and on server shutdown (`BindToClose`).
- **Every DataStore call is in `pcall`.** A failed save is retried on the next autosave.
- **No duplicate rewards.** Each match has a GUID. Rewards are paid from a server-side ledger
  keyed by UserId, so leaving and rejoining keeps your events but cannot pay twice, and the
  GUID is stored in the profile so the same match is never paid again.
- **Saved data is checked on load.** Unknown abilities, colours the player does not own and
  out-of-range numbers are replaced with defaults.

### Match rewards

Paid at full time to players on the pitch, if at least `MinPlayersForRewards` players are
present and the player was in the match for at least 60 seconds.

| | XP | Coins |
|---|---|---|
| Playing | 50 | 20 |
| Win / draw / loss | +50 / +25 / +0 | +20 / +10 / +0 |
| Events | goal 20, assist 15, tackle 5, interception 5, dribble 3, shot on target 3 (see `XpPerEvent` for the rest) | 1 per 10 event XP, up to 40 |
| MVP (highest rating) | | +15 |
| Cap | 400 per match | |

XP scales down for late joiners (never below 25%). Each level needs `100 + 50 × (level − 1)`
XP, up to level 100, and each level-up pays 50 coins. The client is never asked for a result:
every event comes from `BallService`, `ScoringService` and `AbilityService` through
`GameEventService`, and only while the match clock is running.

### Unlocks and the shop

| Item | Unlocks at level | Or buy for |
|---|---|---|
| Lightning Dash | 3 | 300 coins |
| Phantom Run (ultimate) | 4 | 400 coins |
| Curve Shot | 5 | 500 coins |
| Iron Territory (ultimate) | 6 | 600 coins |

Everything else is unlocked from the start. Coins are only earned by playing. Three signature
colours are free; Gold and Violet cost 150 coins and Phantom White 250. Colours are cosmetic:
they tint your dash and elastico trails. There are no random spins and nothing sold gives a
stat advantage.

### Leaderboards

Three OrderedDataStores (level, goals, wins) are written after a rewarded match and read every
2 minutes. The top 10 of each are shown on the RANKINGS tab.

### Phase 4 test checklist

Run in a published test place with API access on and `MinPlayersForRewards = 1` (or 2 clients).

- [ ] On join the badge at the top left shows `LV 1` and 0 coins, and no save warning.
- [ ] Play a full match: the rewards card shows XP, coins and a rating, and the badge updates.
- [ ] Stop and start Play again: level, coins, stats, loadout, number and colour are all kept.
- [ ] Leave mid-match and rejoin before full time: rewards are paid once, at full time.
- [ ] In the loadout menu, locked abilities read `LOCKED · LV n` and cannot be equipped.
- [ ] Buy an ability in the SHOP tab with enough coins: coins drop and it can be equipped.
      With too few coins the purchase is refused.
- [ ] Buy and set a signature colour; your dash trail changes on both clients.
- [ ] Set a shirt number; the name tag above your head shows it.
- [ ] With API access turned off, the game still runs and shows "Progress is not saving".
- [ ] The RANKINGS tab fills in within 2 minutes of a rewarded match.

## Phase 5: animations, sound, VFX and UI

Everything in this phase is presentation. It runs on each client from events the server
already decided, so none of it can change a result.

**No assets were uploaded for this phase.** Animations are code-driven poses, sounds are
files that ship inside the Roblox client, and particles use Roblox's built-in textures. That
makes the project run from a fresh clone, and every one of them is a stand-in you can swap
for a real asset in one config line.

### Animations

`AnimationController` plays seven actions on every character: Kick, PowerKick (shots at 80%
power or more), Pass, Tackle (a slide), Stumble (the tackled player), Celebrate (the scorer)
and Awaken.

- With no asset, each action is a procedural pose: joint rotations blended over the default
  run animation by writing `Motor6D.Transform` in `RunService.Stepped`. R15 characters only;
  R6 characters simply do not animate.
- To use an authored animation, upload it under the experience owner's account and put its
  id in `AnimationConfig.Actions.<Name>.AssetId`. The procedural pose is then skipped.
- The pose angles are in `AnimationController` (`poses.Kick` and so on). They were written
  without seeing them in Studio, so expect to adjust angles, and check the leg swings the
  right way, in the first session.

### Sound

`SoundController` plays everything from `AudioConfig`: kicks (three strengths), ball touches
and bounces, tackles, ability sounds, the EGO-full ping, Awakening, countdown ticks, kickoff,
goal, full time, rewards and menu clicks.

- **The sound ids are stand-ins** (`rbxasset://sounds/...` files such as `collide.wav` and
  `victory.wav`, pitched to fit). I could not check from here that each file still ships with
  the client; a missing one logs a "failed to load" warning in Output and is silent, nothing
  else breaks. Replace them with your own uploads before release.
- `CrowdLoop` is empty, so there is no crowd ambience until you add an asset id.
- Sounds in the world are spatial (quieter with distance). Three SoundGroups (effects, menu,
  crowd) follow the volume sliders in the settings menu.

### VFX

Added to `VfxController`: sparks off the ball on every kick (more for harder kicks), dust on
power kicks, tackles and behind sprinting players, impact sparks on a won tackle, confetti and
a shockwave in the goal, a screen flash on goals and your own Awakening, sparkles rising from
an Awakened player, and camera shake on hard kicks, tackles, goals and Awakening.

### UI

- **Scoreboard** in the top-left corner, laid out like a football broadcast: clock, a
  three-letter name for each team beside a bar in its colour, and the score on a white
  block. A tag beside it shows WARM-UP, KICKOFF, GOAL or FULL TIME, and a line below says
  which team you play for.
- **Banner strip:** goal, countdown and Awakening banners sit on a dark band across the
  screen, edged in the colour of the team concerned.
- **Radar** (`RadarController`): a small map of the pitch with a dot for every player and
  bot in team colours, a yellow dot for the ball and a white-ringed dot for you. It is
  turned so your team always attacks to the right. Bottom-left on PC and gamepad, top-right
  on touch screens. N hides it.
- **Player indicator:** a diamond in your team colour over your own character.
- **Match feed** at the top centre: goals, won tackles and Awakenings, three lines.
- **Results screen** at full time: winner, score, and both teams with goals, assists and
  tackles (replaces the plain "BLUE WINS" banner). Your rewards card sits below it.
- **Settings menu** (O or SETTINGS): effects, menu and crowd volume, camera shake, and
  reduced effects (fewer particles, no flashes or shake). Saved in the player's profile.
- **Feedback:** banners and the countdown pop in, the score pops on a goal, the clock pulses
  red in the last 30 seconds, the stamina bar turns red under 20%, and menu buttons have a
  press animation and click sound.

The HUD is still built from code, not authored in Studio: an authored ScreenGui can't be
created from a text-only repository. `HUDController` keeps every element in one `refs` table,
so swapping in authored UI later means pointing those references at your own instances.

### How it's wired

The server sends two new presentation events on `BallRemote`: `"Action", "Kick", userId,
{kind, power}` and `"Action", "Tackle", userId, {success, victim}`. The `"Goal"` event now
includes `scorerUserId`. Sound, animation and VFX controllers each listen for these.

### Phase 5 test checklist

- [ ] The scoreboard is top-left: clock, BLU, score, RED. It does not cover the LOADOUT button
      or, on a phone, any touch control.
- [ ] The radar shows 22 dots that move with the players, the ball in yellow and you with a
      white ring. Your own goal is on its left whichever team you are on. N hides it.
- [ ] On a phone the radar is top-right and covers no button.
- [ ] A diamond in your team colour floats over your character and returns after a respawn.
- [ ] The pitch is 400 × 260 studs: a sprint from goal to goal takes about 13 seconds.
- [ ] Shooting plays a kick animation, a kick sound and sparks at the ball. A full-power shot
      plays the bigger animation, a louder sound, dust and a small camera shake.
- [ ] The kicking leg swings forward, not backward, and arms and torso do not twist oddly.
- [ ] Passing plays the shorter side-foot animation and the soft kick sound.
- [ ] A tackle shows a slide and dust on both clients. A won tackle makes the victim stumble,
      adds sparks, and adds a feed line.
- [ ] A goal: confetti in the goal mouth, screen flash, the scorer celebrates, the score pops.
- [ ] Awakening: pose, sparkles for the full 8 seconds, flash and shake for the player.
- [ ] Output shows no "failed to load sound" warnings. If it does, replace that id in
      `AudioConfig`.
- [ ] Sounds from the far end of the pitch are quieter than ones next to you.
- [ ] Settings: each volume slider changes its group; camera shake off stops the shake;
      reduced effects removes flashes. Rejoin and the settings are kept (needs saving on).
- [ ] At full time the results screen lists both teams and does not overlap the rewards card
      on a phone-sized screen.

## Phase 6: anti-exploit, optimization and testing

The step-by-step checks for this phase are in [TESTING.md](TESTING.md).

### Anti-exploit

- **Movement guard** (`MovementGuardService`). Characters are simulated on each player's own
  device, so a cheating client can move its character anywhere. Five times a second the
  server compares how far each character moved with what the server's own walk speed allows,
  plus the distance of any dash or lunge it accepted, and checks height and arena bounds. A
  character that fails is put back at its last accepted position and the player gets a strike.
  This closes the teleport and speed-hack gap noted under "Networking decisions".
- **Lag tolerance.** The allowance is a budget that fills over time with a small reserve, so
  movement arriving in clumps on a bad connection is not punished.
- **Request abuse.** Every rejected remote request is counted. More than 300 in a minute
  removes the player.
- **Kicking for movement is off by default.** The thresholds in `SecurityConfig` are untuned
  starting values; a pull-back costs an honest player little, a wrong kick costs a lot. Turn
  on `KickEnabled` after watching real logs.
- **Still open:** a cheater can jitter within about 5 studs, and corrections arrive up to
  0.2 s late. Closing that needs server-simulated characters.

### Optimization

- Each service step is timed. The average is published as `MatchState.ServerStepMs`, steps are
  labelled in the MicroProfiler, and the server warns (naming the slowest service) if the
  4 ms budget is exceeded for 5 seconds.
- Clients watch their own frame rate. Under 28 FPS for 4 seconds, effects are reduced
  automatically until the frame rate recovers. The player's setting is not changed.
- Particle bursts are capped at 40 alive, and sprint dust is skipped for distant players.
- Press **K** for a stats overlay: FPS, ping, server step time, active effects and phase.

### Testing

- Unit tests for the pure modules (ball maths, progression, movement budget, rate limiter,
  loadout rules) run automatically when the server starts in Studio and print a summary to
  Output. They never run on live servers.
- `TESTING.md` has the first-run steps, 13 exploit checks with lines to paste as the cheater,
  performance budgets, a device table and a pre-release list.
- The tests were written by working the expected numbers out by hand. They have not been
  run, so a failure on first run could be a wrong test as easily as a wrong function.

## Sprint 001 test checklist

Run these in Studio with **Clients and Servers** and 2 players. Watch the server's Output and
both clients' Output for errors.

- [ ] The arena builds, and both players spawn in formation on opposite teams, facing the other goal.
- [ ] The countdown freezes both players, and "GO!" starts the clock.
- [ ] Walking into the ball picks it up, and it stays in front of you while you dribble, with no visible lag for the carrier.
- [ ] The other player sees the ball move smoothly at the carrier's feet.
- [ ] A quick tap shoots low and accurate; a full charge shoots hard but sprays. Looking up lifts the ball.
- [ ] A pass with no teammate goes straight along the aim. (With 3 or more players, a pass to a teammate is led.)
- [ ] A tackle from the front within about 7 studs knocks the ball loose. A tackle from behind or out of range misses and slows the tackler.
- [ ] Sprinting drains stamina; stamina refills after a short pause.
- [ ] A shot into the net shows "BLUE/RED SCORES!", plays the goal orbit, adds exactly one to the score and one goal to the scorer's leaderstats, then restarts with a 3-second kickoff.
- [ ] A ball dribbled over the line also counts. A shot that hits the post or bar and stays out doesn't.
- [ ] The clock pauses during the celebration. At 0:00 the result banner shows, and a new match starts after 8 seconds.
- [ ] Leaving while holding the ball drops it.
- [ ] On a phone (Studio Device Emulator, or a real device): all buttons are reachable, shoot charges while held, and nothing sits under the notch.

## Architecture

```
src/
├── shared/                 → ReplicatedStorage.Shared
│   ├── Config/
│   │   ├── GameConfig      match rules, pitch, teams, formation
│   │   ├── BalanceConfig   speeds, stamina, ball, shot, pass, tackle, rate limits
│   │   ├── AbilityConfig   abilities, ultimates, slots, power budget, EGO gains and caps
│   │   ├── AudioConfig     sound ids, volumes, pitch, groups
│   │   ├── SecurityConfig  movement-guard and request-abuse thresholds
│   │   ├── MatchmakingConfig queue rules, timings, MemoryStore names
│   │   ├── PerformanceConfig server and client budgets, adaptive-effects thresholds
│   │   ├── DebugConfig     development switches (run tests in Studio)
│   │   ├── AnimationConfig action lengths and optional animation asset ids
│   │   └── ProgressionConfig levels, rewards, unlocks, colours, data and leaderboard settings
│   └── Util/
│       ├── BallMath        pure maths: dribble point, shot/pass/power/curve velocity, pass target, formation
│       ├── Loadout         pure loadout rules: slot categories, power budget, menu options
│       ├── Progression     pure maths: levels, rating, match rewards, unlock checks
│       ├── MovementMath    pure maths: arena bounds, movement budget
│       ├── Matchmaker      pure rules: who is grouped into a match, team split
│       └── RateLimiter     token bucket
├── server/                 → ServerScriptService.EgoStrikersServer
│   ├── Bootstrap.server    loads services; one ordered, timed Heartbeat step
│   ├── Tests/              TestKit, RunTests.server and Specs/ (Studio only)
│   └── Services/
│       ├── AntiExploitService  rate limits, payload type checks, removal for request abuse
│       ├── MovementGuardService speed, teleport, height and bounds checks
│       ├── MatchmakingService  server role, cross-server queue, rosters, rejoin, return to lobby
│       ├── StadiumService      builds the arena
│       ├── PlayerService       stamina, sprint, walk speed, recovery, leaderstats
│       ├── BallService         possession, dribble, pass, shoot, tackle, curve, EGO events
│       ├── EgoService          EGO meter, gains, per-minute caps
│       ├── AbilityService      loadouts, abilities, cooldowns, Awakening, ultimate modifiers
│       ├── ScoringService      goal-line check, scorer/assist credit
│       ├── MatchService        teams, slots, phases, timer, score, kickoffs
│       ├── BotService          AI players (outfield and goalkeeper) for every empty slot
│       ├── GameEventService    one entry point for gameplay events (feeds EGO and the ledger)
│       ├── DataService         session-locked profiles, autosave, release on leave
│       ├── ProgressionService  match ledger, rewards, unlocks, shop, cosmetics
│       └── LeaderboardService  OrderedDataStore boards
└── client/                 → StarterPlayerScripts.EgoStrikersClient
    ├── ClientBootstrap.client
    ├── Util/
    │   └── UiFx              button press feedback, panel pop-in, pulses
    └── Controllers/
        ├── InputController   PC / gamepad / touch → remotes
        ├── CameraController  shoulder follow, ball cam, goal cinematic
        ├── BallController    local dribble proxy, possession ring, shot-style trail
        ├── AbilityController ability / Awakening input, readiness, movement prediction
        ├── VfxController     ability, Awakening, kick, tackle, goal and sprint effects
        ├── LoadoutController loadout menu
        ├── ProfileController profile, shop, rankings and the rewards card
        ├── SettingsController settings menu and saved options
        ├── SoundController   all audio, volume groups
        ├── AnimationController kick, pass, tackle, stumble, celebrate, awaken
        ├── ResultsController full-time results screen
        ├── PerformanceController frame-rate monitor, adaptive effects, stats overlay
        ├── MatchmakingController find match, searching, rejoin and abandon buttons
        └── HUDController     scoreboard, feed, banners, bars, ability tiles, touch buttons
```

Remotes (`ReplicatedStorage.Remotes`) are defined in `default.project.json`:

| Remote | Direction | Payload |
|---|---|---|
| `BallRemote` | client → server | `"ChargeStart"` · `"Shoot", aim: Vector3` · `"Pass", aim: Vector3` · `"Tackle"` |
| `BallRemote` | server → all | `"Action", "Kick", userId, {kind, power}` · `"Action", "Tackle", userId, {success, victim?}` (presentation only) |
| `PlayerRemote` | client → server | `"Sprint", held: boolean` |
| `MatchRemote` | server → all | `"Goal", {scoringTeam, scorer?, assist?, ownGoalBy?, practice}` · `"MatchEnded", {Blue, Red}` |
| `MatchRemote` | server → one player | `"Rewards", summary` (XP, coins, rating, level-ups) |
| `MatchRemote` | client → server | `"VoteBotDifficulty", levelName` (`""` withdraws the vote) |
| `ProfileRemote` | client → server | `"UnlockAbility", id` · `"BuyColor", id` · `"SetColor", id` · `"SetNumber", n` · `"SetSetting", key, value` |
| `ProfileRemote` | server → requester | `"Result", ok, message` |
| `MatchmakingRemote` | client → server | `"Queue"` · `"Cancel"` · `"Rejoin"` · `"Abandon"` |
| `MatchmakingRemote` | server → requester | `"Status", message` |
| `AbilityRemote` | client → server | `"Use", slot: 1-4, aim: Vector3?` · `"Ultimate"` · `"Equip", slot: 1-5, id: string` (5 = ultimate) |
| `AbilityRemote` | server → clients | `"Fx", abilityId, userId, data?` and `"Awakening", userId, ultimateId` to all · `"EquipResult", ok, reason?` to the requester |

Match state is replicated through attributes on `ReplicatedStorage.MatchState`: `Phase`,
`PhaseEndsAt` (server time), `MatchRemaining`, `ScoreBlue` and `ScoreRed`. Possession is
replicated through the ball's `CarrierUserId` attribute. Stamina is the player's `Stamina`
attribute.

### Networking decisions

- **The ball is server-owned** (`SetNetworkOwner(nil)`), so no client can move it or fake a
  goal. The cost is that everyone sees the ball one ping late. The dribbler, who would notice
  that most, sees a local copy at their feet instead, as the design doc suggests.
- **Shots measure their own charge.** The client sends `ChargeStart` when you press and `Shoot`
  when you release; the server times the gap. The client never sends a power value.
- **Tackle range checks use the characters' replicated positions.** Characters are
  client-owned, so a cheater could teleport next to the carrier. `MovementGuardService`
  (Phase 6) now puts teleporting and speeding characters back, which leaves only small
  jitter. Roblox's Server Authority mode would close the gap fully.
  Server Authority is a whole-project change, so it should be a deliberate decision, not a
  side effect of another task.

## Jumping and headers

Players can jump. The ball stays on the grass when its carrier jumps.

A **header** is the shoot or pass button used without the ball, while a loose ball is in the
air next to your head (at least 3.6 studs above your feet and within 3.8 of your head):

- **Shoot button:** heads it where the camera aims, at 74 studs/s, or 15% harder if you are
  in the air. Looking up or down lifts or drops it.
- **Pass button:** heads it to the teammate you are aiming at, a little slower than a pass.

Jump to reach balls that are too high standing. The server checks the distance and applies a
0.5-second cooldown; a header counts as a shot or pass for goals, assists and saves. Numbers
are in `BalanceConfig.Header`.

**Bots** head and jump too (outfield bots only; keepers catch):

- A loose ball in the air by a bot's head is headed at goal inside 50 studs of it, otherwise
  to a free teammate, otherwise on up the pitch.
- A bot jumps when the ball will pass 6.8 to 13.5 studs above its feet within about a
  quarter of a second, then heads it in the air (15% harder).
- `Bots.HeaderChance` is the chance it wins each header: Easy 0.3, Normal 0.6, Hard 0.8,
  Legend 0.95. `Bots.HeadersEnabled` and `Bots.JumpEnabled` turn the two off.
- Bots have no jump animation; they rise in their run or idle pose and nod for the header.

- [ ] Space jumps; with the ball at your feet it stays on the ground.
- [ ] Punt the ball up as a keeper (or have a friend do it), stand under it and press shoot as
      it reaches your head: it flies where you aim, with a nod of the head.
- [ ] Jump and head a ball that is too high to reach standing.
- [ ] Press pass instead: it goes to a teammate.
- [ ] Pressing shoot with no ball nearby does nothing.
- [ ] Punt a high ball towards a group of bots: one jumps and heads it, near goal at the goal.
- [ ] On Easy bots miss most headers; on Legend almost none.
- [ ] On a phone there is a JUMP button and Roblox's own jump button is hidden.

## Goalkeepers

Each team has one goalkeeper: the last slot of the formation, marked `GK` on the name tag.
Everything below is decided on the server (`BallService`); numbers are in
`BalanceConfig.Goalkeeper`.

| Rule | What happens |
|---|---|
| Hands only in the box | Inside their own penalty area the keeper picks the ball up with their hands, with a longer reach (5.5 studs) and up to 10 studs high. Outside it they are an outfield player. |
| Catch or parry | A ball slower than 95 studs/s is caught. A faster one is parried: it bounces away at 40% speed and nobody can catch it for half a second. Both count as a **save** if an opponent kicked it (XP, EGO, a `saves` stat, a line in the match feed). |
| Dive | The tackle button dives towards where the ball is heading instead of tackling. For about half a second the keeper's reach is 4.5 studs longer. 1.4 s cooldown. |
| Safe in the hands | A ball in the keeper's hands cannot be tackled and cannot score. Abilities that need the ball at your feet are blocked while holding it. |
| Six seconds | The keeper must release within 6 seconds, or the ball is dropped at their feet and they cannot pick it up again for 1.2 s. |
| Throw and punt | While holding: pass = a throw (faster and 1.6× the range of a pass), shoot = a punt (high and long; charge still matters). |
| Leaving the box | Carrying the ball out of the penalty area puts it down at the keeper's feet, where it can be tackled. |
| Back-pass | A deliberate pass from a teammate cannot be picked up with the hands; the keeper controls it with their feet. Turn off with `BackPassRule = false`. |

The keeper slot is the last one to fill, so a team with fewer than 11 players has no human
goalkeeper and gets an AI one (below). To play in goal yourself in Studio, set
`StudioPlayAsGoalkeeper = true` in `src/shared/Config/DebugConfig.luau`: the first player on
each team becomes the keeper, and that team's bot leaves.

Not included: penalties, goal kicks, corners and throw-ins (the pitch is still walled), and
fouls for handling outside the box (the keeper simply cannot use hands there).

### AI goalkeepers

A team with nobody in the goalkeeper slot gets a bot, marked `GK BOT`, in a yellow-tinted
shirt with white gloves. It leaves within half a second of a human taking the slot and
returns if they go. The other empty slots are filled by outfield bots (see [Bots](#bots)).

| Behaviour | Detail |
|---|---|
| Positioning | Stands on the line between the ball and the middle of the goal, 8 studs out, and comes out up to 16 studs as the ball gets close. Never leaves the space between the posts. |
| Shots | After a 0.22 s reaction delay it runs across to where the shot is heading (24 studs/s, a little slower than a sprinting player) and dives if the ball is about to pass out of reach. |
| Catch and parry | The same limits as a human keeper: 5.5 studs of reach (10 while diving), catches under 95 studs/s, parries anything faster. |
| Loose balls | Runs out to a slow ball anywhere in its own box and picks it up. |
| Distribution | Holds for 1.2 to 2.4 s, then throws to the teammate with the most space within 150 studs. If nobody is free it kicks long. |
| Back-passes | Bots pick up passes from teammates (they cannot play with their feet). |

Bots are safe in the same ways as human keepers: a ball in a bot's hands cannot be tackled
or scored. They earn and are credited with nothing: a bot's save shows in the feed, but
there is no scorer or assist for anything that follows a bot's throw.

`BotService` moves the bots; the decisions are pure functions in
`src/shared/Util/KeeperBrain.luau` (unit tested); `BallService` decides what a bot catches.
Tuning is in `BalanceConfig.GoalkeeperBot`. To make bots easier to beat, raise
`ReactionSeconds` or lower `SprintSpeed`; to turn them off, set `Enabled = false`.

The bot keeper is a full character like the other bots (see [Bots](#bots)) and plays the
dive pose when it dives or parries.

### AI goalkeeper test checklist

- [ ] Set `Bots.OutfieldPerTeam = 0` to test the keepers without 20 other bots in the way.
- [ ] Play alone: a `GK BOT` stands in each goal and shifts sideways as you carry the ball across the pitch.
- [ ] A slow shot straight at the bot is caught, held for a moment, then kicked long (or thrown to a teammate in a 2-player test).
- [ ] A full-charge shot at the bot is parried and shows "SAVE  Red keeper" in the feed.
- [ ] A hard shot into the far corner from close range scores.
- [ ] Roll the ball slowly into the box: the bot comes out and picks it up. You cannot tackle it from the bot's hands.
- [ ] Set `StudioPlayAsGoalkeeper = true`: your team's bot is gone and you are `GK`.
- [ ] The stats overlay (K) still shows a server step under 1 ms.

### Goalkeeper test checklist

- [ ] With `StudioPlayAsGoalkeeper = true`, your name tag reads `GK` and the HUD shows a goalkeeper hint.
- [ ] In your box, walking into a loose ball lifts it to chest height; pass throws it, shoot punts it.
- [ ] Hold it for 6 seconds: it drops and "TOO SLOW" shows.
- [ ] Walk out of the box while holding: the ball goes to your feet.
- [ ] Two players: a slow shot is caught, a full-charge shot is parried, and both show "SAVE" in the feed.
- [ ] Two players: R in the box dives towards the ball; the opponent cannot tackle a held ball.
- [ ] Two players on one team: a pass back to the keeper is taken with the feet, not the hands.

## Bots

Every formation slot that no player holds is filled by a bot, so a match is always
11 v 11: press Play alone and you get 10 bot teammates and 11 bot opponents. A bot leaves
within half a second of a player taking its slot, and comes back if they go. There are no
bots on the lobby server's warm-up pitch.

What an outfield bot does, in order of priority:

| Situation | Behaviour |
|---|---|
| Has the ball, in range | Shoots at a random spot in the goal from within 62 studs, unless the angle is hopeless. Charge and accuracy vary. |
| Has the ball, pressed | Passes to the teammate with the most space (it prefers players to other bots, and forward passes). With nobody free and a tackler on top of it, it clears up the pitch. |
| Has the ball, free | Dribbles at goal, stepping around a defender in its way. After 3.5 s it looks for a pass anyway. |
| Nearest to a loose ball | The two closest bots on each team run to it. |
| Opponent has the ball | The two closest bots press the carrier and tackle from 5.5 studs (60% chance each time, 1.6 s between tries). A missed tackle leaves the bot stuck for a moment, like a player. |
| Otherwise | Holds its formation spot, which slides with the ball, steps up when its team has the ball and drops when it does not. |

Bots play by the players' rules: the same pickup reach, pass and shot speeds, tackle range and
facing check, kick immunity and stumble. You can pass to bot teammates, tackle bots and be
tackled by them.

### Bot sprinting and abilities

**Sprinting.** Outfield bots move at the players' speeds (21 walking, 30 sprinting, 8% slower
with the ball) and have the same stamina: 100, draining 22 a second while sprinting and
refilling after a short rest. They sprint to chase a loose ball, press, dribble, and get back
when badly out of position, and they walk the rest of the time. A bot that runs out walks
until it has recovered, so a long chase tires it just as it tires you.

**Abilities.** Bots use the players' abilities with the same cooldowns, stamina costs and
numbers from `AbilityConfig`, and the same effects and sounds. The loadout depends on the
formation role:

| Role | Abilities |
|---|---|
| Strikers | Lightning Dash, Elastico, Power Shot |
| Midfielders | Quick Turn, Elastico, Curve Shot |
| Backs | Lightning Dash, Quick Turn |
| Goalkeeper | none |

| Ability | When a bot uses it |
|---|---|
| Lightning Dash | Chasing a loose ball 14 to 45 studs away, or carrying the ball with nobody within 16 studs and too far out to shoot. |
| Elastico | Carrying the ball with an opponent within 7 studs: it sidesteps away. Tackles miss for 0.55 s and the tackler is wrong-footed for 1.1 s. That includes your tackles. |
| Quick Turn | The same moment, if it has no Elastico ready: a short burst and 0.3 s in which tackles miss. |
| Power Shot | Instead of a normal shot, when in shooting range. |
| Curve Shot | The same, bending back onto goal. |

A bot does not use an ability every time it could: each chance is a 55% roll
(`AbilityUseChance`), and if it decides not to, it waits 1.5 s before considering that
ability again. Like players, bots cannot use abilities in the warm-up. Bots do not use
Field Vision.

### Bot EGO and Awakening

Outfield bots have an EGO meter that fills exactly as a player's does: the same events and
gains (pass 3, tackle 5, interception 6, shot on target 5, goal 20), the same per-minute
caps, only while the match clock runs, and nothing during an Awakening. Goalkeeper bots
have no meter.

A full meter is spent on an 8-second Awakening with the ultimate for the bot's role:

| Role | Ultimate | Effect on the bot |
|---|---|---|
| Strikers | Predator Strike | Shots 30% faster with no spread; collects loose balls from 1.5 studs further. |
| Midfielders | Phantom Run | 35% faster, free sprinting, no slowdown with the ball, and it cannot be tackled. |
| Backs | Iron Territory | Tackles reach 60% further with 0.35 s between tries; opposing carriers within 12 studs are slowed 20%. This slows you too. |

**Deciding when.** A bot does not Awaken the moment the meter fills. It waits for a moment
its ultimate is good for (`BotBrain.shouldAwaken`, unit tested):

- **Predator Strike:** it has the ball and is within about 87 studs of goal, so the shot comes inside the eight seconds.
- **Phantom Run:** it has the ball and a defender is within 12 studs, or it is chasing a loose ball at least 20 studs away.
- **Iron Territory:** the other team has the ball within 30 studs.
- **Any:** if the meter has been full for 25 seconds, it uses it the next time it has the ball or is one of the bots going to it.

An Awakened bot glows in its ultimate's colour, plays the Awakening pose, burst and sound,
and is announced on the banner and in the feed ("Red BOT 9 AWAKENED"). Awakenings end after
a goal and at full time, as for players. A player's Iron Territory slows bot carriers, and
a bot's slows players. Each bot's meter is on its model as the `Ego` attribute.

Settings in `BalanceConfig.Bots`: `EgoEnabled`, `Ultimates` (by role), and the timing
numbers (`PredatorRangeFactor`, `PhantomPressure`, `PhantomChaseDistance`, `IronRange`,
`AwakenForceAfterSeconds`).

### Bot difficulty

Four levels, set in `BalanceConfig.BotDifficulty`. A level is a list of overrides on the
bot tuning; `Normal` overrides nothing, so it is exactly the numbers in `Bots` and
`GoalkeeperBot`.

| | Easy | Normal | Hard | Legend |
|---|---|---|---|---|
| Speed | 90% | 100% | 100% | 100% |
| Bots sent to the ball | 1 | 2 | 2 | 3 |
| Tackle: chance / wait | 35% / 2.4 s | 60% / 1.6 s | 80% / 1.2 s | 95% / 0.9 s |
| Time on the ball before acting | 0.8 s | 0.45 s | 0.3 s | 0.2 s |
| Shot: range / wildness | 50 / 1.0 | 62 / 0.7 | 68 / 0.4 | 72 / 0.15 |
| Uses a ready ability | 20% | 55% | 80% | 100% |
| EGO and Awakening | off | on | on, sooner | on, soonest |
| Keeper: reaction / speed | 0.4 s / 23 | 0.22 s / 28 | 0.14 s / 30 | 0.07 s / 30 |

Difficulty changes how well bots decide and how often they make mistakes. It never gives
them more than a player has: no level raises speed above a player's, or reach, shot power,
tackle range or stamina. Both teams' bots use the same level.

**Players choose in the Settings menu** (O, or the SETTINGS button). Under the sliders
there is a "Bot difficulty" row with a button per level:

- Everyone on the server has one vote. Press a level to vote for it; press it again to take
  the vote back. Each button shows how many votes it has, and yours is highlighted.
- The level with the most votes wins. On a tie the current level stays if it is one of the
  tied ones; otherwise the easier level wins, so a split vote never makes the game harder.
- Changing level replaces every bot, so a change waits for the end of the match. The menu
  says what is coming ("Hard from the next match"). If you are alone on the server it
  changes at once.
- On a private server the owner's choice wins outright while they are there.
- Votes last for the visit; they are not saved.

The server checks every vote (a real level name, rate limited) and does the counting, in
`BotService`; the rules are the pure function `BotDifficulty.tally`, which is unit tested.
`BotDifficulty.Choice` in `BalanceConfig` has the switches: `Enabled`,
`PrivateServerOwnerDecides` and `ImmediateWhenAlone`.

**Other ways to set the level.**

- The level a server starts on: `BotDifficulty.Level` in `BalanceConfig` (default `"Normal"`).
- While the game runs, from the server: set the `BotDifficulty` attribute on
  `ReplicatedStorage.MatchState`. In Studio, switch to the server view and run this in the
  command bar:

  ```lua
  game.ReplicatedStorage.MatchState:SetAttribute("BotDifficulty", "Hard")
  ```

  Within half a second every bot is replaced by one on the new level (meters, cooldowns and
  stamina start fresh). A name that is not a level is ignored and the attribute is put back.
- From your own server code: `BotService.SetDifficulty("Hard")` and `BotService.GetDifficulty()`.

  If players have voted, their vote takes over again the next time its result changes.

The stats overlay (K) shows the level in use.

To add or adjust a level, edit `BotDifficulty.Levels`; list any new level in `Order`. A unit
test checks that every override names a setting that exists.

Settings in `BalanceConfig.Bots`: `SprintEnabled`, `AbilitiesEnabled`, `AbilityUseChance`,
`Loadouts`, and the trigger distances (`DashChaseMin`, `DashChaseMax`, `DashFreeSpace`,
`SkillRadius`).

Bots earn and are credited with nothing. A bot's goal counts on the scoreboard and names
the bot, but nobody gets the goal or an assist; your pass to a bot counts as a completed pass, and your tackle on a bot as a tackle.

`BotService` moves the bots and decides; the maths is in `src/shared/Util/BotBrain.luau`
and `KeeperBrain.luau` (both unit tested); `BallService` applies the rules through
`BotKick` and `BotTackle`. Tuning is in `BalanceConfig.Bots`:

- `OutfieldPerTeam` (default 10): lower it for fewer bots, or 0 for goalkeepers only.
- `FillEmptyTeams` (default true): set false to give bots only to teams that have a player.
- `Enabled = false` turns outfield bots off; `GoalkeeperBot.Enabled` does the same for keepers.
- Difficulty: use the levels in `BotDifficulty` (see Bot difficulty) rather than editing
  these numbers one at a time.

### Bot characters and animations

Bots are real R15 characters: Roblox's standard blocky rig, dressed in a team kit with a
face and hair. The server asks Roblox for the rig once at start-up and clones it for every
bot.

| Animation | How |
|---|---|
| Idle and run | Roblox's standard R15 animations, played by the server and matched to the bot's speed. The ids are in `AnimationConfig.Bots`; swap in your own if you like. |
| Kick, power kick, pass, tackle, stumble, dive | The same procedural poses players use, played on each client. The server's action events carry the bot's model name. |
| Holding the ball (keeper) | The arms-out hold pose, as for a human keeper. |
| Goal celebration | A bot that scores celebrates at once (arms up, hopping), and the other bots on its team join in within 0.6 s. Bots also celebrate a player teammate's goal. Nobody celebrates an own goal. Set `AnimationConfig.Bots.TeamCelebrationSpreadSeconds = 0` for the scorer only. |

All bots stand still while a goal is celebrated, as they do for the kickoff countdown. A
bot's goal shows its label ("BOT 7") on the goal banner and in the feed; it still earns
nothing.

The possession ring is drawn under a bot that has the ball. Bot models live in
`Workspace.Bots`, named `Bot_<Team>_<slot>`, and the ball's `CarrierBot` attribute names the
one in possession.

If the rig cannot be created (for example Studio is offline), a warning is printed and bots
fall back to plain block figures with no animation; everything else works the same.

### Kits and faces

Everything a bot wears is made from colours, simple shapes and text, so it needs no
uploaded assets. It is all set in `src/shared/Config/KitConfig.luau` and applied by
`src/server/Bots/BotAppearance.luau`.

| Part | Detail |
|---|---|
| Kit | Shirt, trim, shorts and sock colours per team, plus a shirt pattern: `Plain`, `Stripes`, `Hoops` or `Sash`. Blue wears blue with white stripes and navy shorts; Red wears red with a white sash and white shorts. |
| Goalkeeper kit | Its own colours (yellow for Blue, green for Red), long sleeves and white gloves. |
| Shirt number | Large on the back, small on the chest. Traditional numbers by position (keeper 1, strikers 9 and 10, and so on; `KitConfig.Numbers`). The name tag and goal banner use the same number, so "BOT 9" is the striker. |
| Face | The classic Roblox face, which ships with every client. Add your own decal ids to `KitConfig.Faces` for variety. |
| Skin and hair | Six skin tones, six hair colours and six hair styles (short, flat top, long, headband, mohawk, bald). Hair is a few blocks welded to the head. |

Each bot's look is chosen from its team and slot, so the same bot looks the same in every
match and on every server.

The pattern and numbers are drawn on the shirt's front and back only (not the sides or
sleeves), and hair is blocky. For photo-quality kits you would upload shirt textures and
hair accessories; `BotAppearance.apply` is the one place to change.

Known limits:
- A match against bots pays the normal XP and coins, and one player is enough to start a
  match (`MinPlayersToStart = 1`). Before a public release, decide whether bot matches
  should pay less.
- Up to 21 bots run on the server, each with a Humanoid. Check the server step in the stats
  overlay (K); lower `OutfieldPerTeam` if it is too high.

### Bot test checklist

- [ ] Blue bots wear striped shirts and Red bots a sash, each with a number front and back; keepers wear a different colour and gloves.
- [ ] Bots have faces, and varied skin tones and hair. Stop and start the game: each bot looks the same as before.
- [ ] Bots are full characters in kit colours, stand with an idle animation and run with a run animation. No `[BotService]` warning in the Output.
- [ ] A bot's kick, tackle and stumble show a pose; the bot keeper stretches when it dives.
- [ ] A ring in the team colour follows the bot that has the ball.
- [ ] Bots sprint to the ball and walk back into shape; after a long chase a bot slows to a walk for a while.
- [ ] A striker bot in range sometimes hits a Power Shot (red shockwave, very fast); a midfielder a Curve Shot that bends.
- [ ] Close down a bot with the ball: sometimes it sidesteps (Elastico) and your tackle misses and leaves you stuck for a second.
- [ ] A bot far from a loose ball sometimes dashes (blue trail).
- [ ] In the warm-up before a match starts, bots use no abilities.
- [ ] Select a bot in `Workspace.Bots` during a match: its `Ego` attribute rises as it passes, tackles and shoots.
- [ ] After a few minutes a bot Awakens: it glows, the banner and feed name it, and it lasts 8 seconds.
- [ ] An Awakened midfielder (blue glow) cannot be tackled; near an Awakened back (orange glow) you move slower with the ball.
- [ ] To test quickly, set `EGO.Gains.Pass` high in `AbilityConfig` for one run so meters fill in seconds.
- [ ] The stats overlay (K) shows `Bots  Normal`. From the server view, set the `BotDifficulty` attribute to `Easy`: the bots are replaced, the Output prints the new level, and they tackle and shoot worse and never Awaken.
- [ ] Set it to `Legend`: three bots go to the ball and they rarely miss a tackle. Set it to `Nonsense`: nothing changes and the attribute goes back.
- [ ] Open Settings (O): the "Bot difficulty" row shows four levels. Alone, press HARD: it highlights with "1", the bots are replaced at once, and the line reads "Bots are on Hard".
- [ ] Press HARD again: the vote is withdrawn and the level stays where it is.
- [ ] Two players during a match: one votes Easy. The line reads "Easy from the next match" and the bots change when the match ends. Each then votes for a different level: the easier one wins.
- [ ] Play alone: both teams line up with 11 (you, nine numbered bots and a `GK BOT` on yours).
- [ ] After kickoff the nearest bots go to the ball and the rest keep their shape.
- [ ] A bot with the ball dribbles towards the other goal, passes when you close it down, and shoots near the box.
- [ ] Tackle a bot (R): the ball pops loose and the bot stumbles. The feed says you won the ball from a bot.
- [ ] Carry the ball at a bot: it tackles you, and sometimes misses.
- [ ] Pass (E) towards a bot teammate: it collects the ball; you get pass credit.
- [ ] A bot scores: the score changes, the banner names it ("BOT 7"), it celebrates and its bot teammates join in. The other team's bots stand still.
- [ ] You score: your bot teammates celebrate.
- [ ] Two players: the second player takes a bot's place on the other team within a second.
- [ ] Stats overlay (K): note the server step with 21 bots.

## Pitch size

One line in `src/shared/Config/GameConfig.luau` sets the pitch: `local PITCH_SIZE = "Match"`.
Walls, goals, markings, spawn positions, goal detection, movement bounds and the radar all
follow it.

| Preset | Studs | Real size | Goal (studs) | Notes |
|---|---|---|---|---|
| `Match` (default) | 400 × 260 | 112 × 73 m | 28 × 10 | A touch larger than a real pitch, for 11 a side. |
| `Full` | 375 × 243 | 105 × 68 m | 26 × 9 | A real football pitch. |
| `Grand` | 520 × 336 | 146 × 94 m | 30 × 10 | Larger than a real pitch. |
| `Mega` | 1500 × 1500 | 420 × 420 m | 40 × 12 | An enormous square field. Needs much faster movement and longer matches. |
| `SevenASide` | 214 × 143 | 60 × 40 m | 24 × 9 | Fits 5 to 7 a side. |
| `Futsal` | 140 × 84 | 39 × 23.5 m | 24 × 9 | The original arena. |
| `Square` | 100 × 100 | 28 × 28 m | 24 × 9 | A small square arena for 3 to 5 a side. |

The scale is 1 stud ≈ 0.28 m. Players jog at 21 studs/s and sprint at 30, so crossing the
`Match` pitch takes about 13 seconds at a sprint.

Passing is tuned for `Match`, `Full` and `Grand`: `Pass.MaxSpeed` 100, `Pass.MaxRange` 130,
`Ball.GroundDragPerSecond` 0.72, `Bots.PassRange` 120, `GoalkeeperBot.ThrowRange` 200. For
the small presets use 82, 90, 0.9, 85 and 150.

## Tuning

Every feel number is in `src/shared/Config/BalanceConfig.luau`, with comments. The first
ones to try in playtests:

- `Ball.DribbleDistance` and `DribbleResponsiveness`: how tight close control feels.
- `Shot.MaxChargeSeconds`, `SweetSpotEnd` and `OverchargeSpreadDeg`: the shot timing skill.
- `Tackle.Range` and `FacingDot`: how forgiving tackles are. Range includes the lunge.
- `Ball.GroundDragPerSecond`: how far passes roll.

## Not built yet

- **Phase 6 follow-ups:** tune `SecurityConfig` with real players and then enable kicking,
  automated tests for the services, and analytics.

- **Goalkeeper follow-ups:** a way to choose who plays in goal, penalties, goal kicks and
  corners.
- **Bot follow-ups:** uploaded shirt textures and hair accessories, remembering a player's
  difficulty vote between visits, rewards scaled by difficulty, off-the-ball runs, and reduced rewards for matches against bots.
- **Phase 2 follow-ups:** parties, skill-based matching, region preference, a penalty for
  abandoning, and restoring the EGO meter on rejoin.
- **Phase 3 follow-ups:** sounds, Awakening animations, 2 or 3 more abilities after the first
  balance tests (a Defence-category ability for slot 4 first), and the remaining ultimates from
  the design doc (Emperor's Curve, Spatial Collapse).
- **Phase 4 follow-ups:** character customisation beyond number and colour (kits, hair,
  celebrations), daily and weekly missions, friend and country leaderboards, and data
  versioning or rollback tools for live operations.
- **Phase 5 follow-ups:** real assets in place of the stand-ins (authored animations, uploaded
  sounds, a crowd loop, music), an authored HUD, a main menu, and a goal replay.
- **Art:** `StadiumService` skips building if `Workspace` already has a model named `Stadium`.
  A replacement arena has to keep the dimensions in `GameConfig.Pitch`, because goal
  detection and spawns read those numbers, not the parts.
