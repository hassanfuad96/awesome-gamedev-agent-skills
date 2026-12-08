# EGO STRIKERS: Roblox starter project

Sprint 001, "Football Foundation", from the EGO STRIKERS game design document: one pitch, one
ball, and the core football actions, all decided by the server. The project is managed with
[Rojo](https://rojo.space): the Luau source lives in `src/`, and Rojo syncs it into Studio.

> **Status: written, not yet run.** The code has not been opened in Studio or checked with
> selene or luau-lsp. Treat the first Play session as the real test, and use the checklist
> below.

## What's in it

| Area | Done in this sprint |
|---|---|
| Arena | Futsal-size pitch (140 × 84 studs) with markings, rebound walls, invisible ball barriers and two goals with nets. Built at startup by `StadiumService`. |
| Ball | A server-owned physics ball with three states: free (rolls with drag), held (dribbling) and dead (after a goal). One owner at a time. |
| Dribbling | The ball stays in front of the carrier's feet and runs further ahead at speed. The carrier sees a local copy of the ball, so dribbling has no lag. |
| Passing | Aim with the camera. The server picks the teammate inside a 45° cone and leads the pass to where they are running. With no teammate in the cone, the ball goes along the aim. |
| Shooting | Hold to charge, release to shoot. The server times the charge itself. Charging past the sweet spot (85%) adds power but also spread and height, so a full charge is not always the best shot. Looking up or down with the camera changes the height. |
| Tackling | A lunge plus a server check of range and facing. A clean tackle knocks the ball loose towards you and slows the carrier briefly. A missed tackle slows you instead, and tackles have a cooldown. |
| Sprint | Hold to sprint, which uses stamina. The server sets every walk speed. Dribbling and recovering from a tackle slow you down. |
| Match | Blue and Red teams (up to 5 each) in formation slots. A 5-second countdown, a 5-minute clock that pauses after goals, a kickoff for the team that conceded, a results screen, then the next match. |
| Goals | Checked on the server: the whole ball must cross the line between the posts and under the bar. The ball is marked dead in the same frame, so a goal can't count twice. The game credits scorer, assist and own goals. |
| HUD | Score, timer and phase at the top. Countdown and goal banners. Stamina bar, shot-charge bar with a sweet-spot marker, and a locked EGO bar. Touch buttons that dim when an action isn't available. Key hints on PC. |
| Camera | Over-the-shoulder follow camera (drag or right mouse to rotate, zoom 9 to 26), an optional ball cam, and a short orbit of the goal after a score. |
| Anti-exploit | Rate limits on every remote. Clients only send an action and an aim direction. The server checks possession, range, cooldowns and match phase before anything happens. |

`AbilityConfig` holds the six starting abilities, the slot rules and the EGO gain values from
the design doc. Nothing reads it yet; it sets the data shape for Phase 3.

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

## Controls

| Action | PC | Gamepad | Touch |
|---|---|---|---|
| Move | WASD | Left stick | Thumbstick (left) |
| Camera | Right mouse drag, scroll to zoom | Right stick | Drag the screen |
| Shoot (hold to charge) | Left mouse or F | R2 | SHOOT |
| Pass | E | X | PASS |
| Tackle | R | B | TACKLE |
| Sprint | Hold Left Shift | L2 | SPRINT (toggle) |
| Ball cam | C | Y | BALL CAM |

Jumping is turned off (`CharacterJumpHeight = 0`), which also hides the mobile jump button.
Shift lock is off because Left Shift is sprint.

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
│   │   └── AbilityConfig   Phase 3 data (abilities, slots, EGO gains)
│   └── Util/
│       ├── BallMath        pure maths: dribble point, shot/pass velocity, pass target, formation
│       └── RateLimiter     token bucket
├── server/                 → ServerScriptService.EgoStrikersServer
│   ├── Bootstrap.server    loads services; one ordered Heartbeat step
│   └── Services/
│       ├── AntiExploitService  rate limits, payload type checks
│       ├── StadiumService      builds the arena
│       ├── PlayerService       stamina, sprint, walk speed, recovery, leaderstats
│       ├── BallService         possession, dribble, pass, shoot, tackle
│       ├── ScoringService      goal-line check, scorer/assist credit
│       └── MatchService        teams, slots, phases, timer, score, kickoffs
└── client/                 → StarterPlayerScripts.EgoStrikersClient
    ├── ClientBootstrap.client
    └── Controllers/
        ├── InputController   PC / gamepad / touch → remotes
        ├── CameraController  shoulder follow, ball cam, goal cinematic
        ├── BallController    local dribble proxy, possession ring
        └── HUDController     scoreboard, banners, bars, touch buttons
```

Remotes (`ReplicatedStorage.Remotes`) are defined in `default.project.json`:

| Remote | Direction | Payload |
|---|---|---|
| `BallRemote` | client → server | `"ChargeStart"` · `"Shoot", aim: Vector3` · `"Pass", aim: Vector3` · `"Tackle"` |
| `PlayerRemote` | client → server | `"Sprint", held: boolean` |
| `MatchRemote` | server → all | `"Goal", {scoringTeam, scorer?, assist?, ownGoalBy?, practice}` · `"MatchEnded", {Blue, Red}` |
| `AbilityRemote` | reserved | Phase 3; no handler yet |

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
  client-owned, so a cheater who teleports could still beat this. Movement-speed checks
  (AntiExploit, Phase 6) or Roblox's Server Authority mode would close that gap.
  Server Authority is a whole-project change, so it should be a deliberate decision, not a
  side effect of another task.

## Tuning

Every feel number is in `src/shared/Config/BalanceConfig.luau`, with comments. The first
ones to try in playtests:

- `Ball.DribbleDistance` and `DribbleResponsiveness`: how tight close control feels.
- `Shot.MaxChargeSeconds`, `SweetSpotEnd` and `OverchargeSpreadDeg`: the shot timing skill.
- `Tackle.Range` and `FacingDot`: how forgiving tackles are. Range includes the lunge.
- `Ball.GroundDragPerSecond`: how far passes roll.

## Not built yet (next phases)

- **Phase 2:** matchmaking across servers (MemoryStore + TeleportService), a `MinPlayersToStart`
  that fits the queue, rejoin handling, and a full results screen.
- **Phase 3:** `AbilityService` built on `AbilityConfig`, the EGO meter, Awakening, and the
  six starting abilities.
- **Phase 4:** a `DataService` (session-locked DataStore), XP, coins and persistent stats.
- **Phase 5:** animations (kick, tackle, celebration), sound, VFX, and authored UI that replaces
  the code-built HUD.
- **Art:** `StadiumService` skips building if `Workspace` already has a model named `Stadium`.
  A replacement arena has to keep the dimensions in `GameConfig.Pitch`, because goal
  detection and spawns read those numbers, not the parts.
