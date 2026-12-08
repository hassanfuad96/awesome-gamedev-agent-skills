# EGO STRIKERS: testing guide

How to check the game works, cannot be cheated in the ways we know about, and runs well.
Nothing in this project has been run in Studio yet, so the first pass through this guide is
also the first real test of the code. Expect to find and fix errors in step 1.

## 1. First run (10 minutes)

1. Sync or build the project (see the README) and press **Play**.
2. Open **View → Output**. Fix any red error before going further; an error at startup stops
   every service after it.
3. Look for the unit-test summary: `[Tests] N passed, 0 failed, N total`.
4. Press **K** for the stats overlay (FPS, ping, server step time, active effects).

## 2. Unit tests

The tests in `src/server/Tests/Specs` run automatically each time the server starts in Studio
and never on live servers. Turn them off with `DebugConfig.RunTestsInStudio`.

| Spec | Covers |
|---|---|
| `BallMath.spec` | dribble point, shot speed, spread and height, pass target choice, pass lead, curve shot, formation |
| `Progression.spec` | level curve, match rewards and caps, rating, unlock rules, profile reconcile |
| `MovementMath.spec` | arena bounds and the movement-guard budget |
| `RateLimiter.spec` | remote rate limiting |
| `Matchmaker.spec` | who is grouped into a match, short-queue rules, team split |
| `Loadout.spec` | loadout rules, and that `AbilityConfig` and `ProgressionConfig` agree with each other |

A failure prints `[Tests] FAIL  <spec> > <test>: expected X, got Y`. The maths specs use their
own tuning tables, so changing balance numbers does not break them. `Loadout.spec` reads the
real configs on purpose: it fails if a config edit leaves an ability with no slot or makes the
default loadout illegal.

To add a test, create `Something.spec.luau` in `Specs` that returns `function(t)` and calls
`t.test("name", function() ... end)`. The checks are listed at the top of `Tests/TestKit.luau`.

Only pure modules are unit-tested. Services that need players, physics or DataStores are
covered by the manual checks below.

## 3. Multiplayer checks

Use **Test → Clients and Servers** with 2 players (4 if your machine allows). The per-phase
checklists are in the README; run them in this order:

1. Sprint 001 checklist (ball, passing, shooting, tackling, goals, match flow)
1. Goalkeeper checklist (README "Goalkeepers"; set `StudioPlayAsGoalkeeper = true` first)
1. AI goalkeeper checklist (README "AI goalkeepers"; works alone)
1. Bot checklist (README "Bots"; works alone)
2. Phase 3 checklist (loadouts, abilities, EGO, Awakening)
3. Phase 4 checklist (saving, rewards, shop, leaderboards) in a published test place
4. Phase 5 checklist (animations, sound, effects, results, settings)

The MVP acceptance criteria from the design document map to these checks:

| Criterion | Where it is checked |
|---|---|
| Players can complete a full match | Sprint 001 checklist |
| Ball possession is never held by two players | `BallService` has one `carrier`; watch the possession ring with 2+ clients |
| A goal counts exactly once | Sprint 001 checklist (score and leaderstats rise by one) |
| Abilities respect cooldown and stamina | Phase 3 checklist |
| Progression persists after leaving | Phase 4 checklist |
| Rejoining does not grant duplicate rewards | Phase 4 checklist (leave mid-match, rejoin) |
| Playable on mobile | Section 6 below |

## 4. Exploit checks

Each check plays the cheater. In a **Clients and Servers** test, click into a client window
and paste the line into that client's command bar (**View → Command Bar**). Watch the server
window's Output for the warning.

| # | Cheat | Paste on the client | Expected |
|---|---|---|---|
| 1 | Teleport | `game.Players.LocalPlayer.Character:PivotTo(CFrame.new(40, 4, 0))` | Pulled back to where you were within about a second. A strike is counted. |
| 2 | Speed | `game.Players.LocalPlayer.Character.Humanoid.WalkSpeed = 120` then run | Pulled back repeatedly. After 5 strikes: `[MovementGuard] ... 5 strikes` on the server. |
| 3 | Fly | `game.Players.LocalPlayer.Character:PivotTo(CFrame.new(0, 40, 0))` | Pulled back. |
| 4 | Leave the arena | `game.Players.LocalPlayer.Character:PivotTo(CFrame.new(300, 4, 0))` | Pulled back. |
| 5 | Move in the countdown | Run cheat 2 during the kickoff countdown | Pulled back; nobody gets a head start. |
| 6 | Remote spam | `for i = 1, 400 do game.ReplicatedStorage.Remotes.BallRemote:FireServer("Tackle") end` | At most a handful of tackles are processed. The player is removed: "Too many invalid requests". |
| 7 | Bad payloads | `local r = game.ReplicatedStorage.Remotes; r.BallRemote:FireServer("Shoot", "x"); r.BallRemote:FireServer("Shoot", Vector3.new(0/0, 0, 0)); r.AbilityRemote:FireServer("Equip", 99, {}); r.ProfileRemote:FireServer("SetNumber", 1e9)` | No server errors. Nothing changes. |
| 8 | Shoot without the ball | `game.ReplicatedStorage.Remotes.BallRemote:FireServer("Shoot", Vector3.new(1, 0, 0))` while the other player has it | Nothing happens. |
| 9 | Move the ball | `workspace.Ball.CFrame = CFrame.new(69, 3, 0)` | Only that client sees it move. No goal, no score change. |
| 10 | Free unlock | `game.ReplicatedStorage.Remotes.ProfileRemote:FireServer("UnlockAbility", "CurveShot")` with too few coins | Refused: coins and unlocks unchanged. |
| 11 | Equip a locked ability | `game.ReplicatedStorage.Remotes.AbilityRemote:FireServer("Equip", 3, "CurveShot")` at level 1 | Refused with a "locked" message. |
| 12 | Skip cooldowns | `for i = 1, 10 do game.ReplicatedStorage.Remotes.AbilityRemote:FireServer("Use", 1) end` | The ability fires at most once; stamina is spent at most once. |
| 13 | Ask for rewards | There is no remote that grants XP, coins, goals or EGO. Search `src/server` for `OnServerEvent`: every handler takes an action name and validates it. | Nothing to call. |

Honest play must stay smooth while these protections are on:

- [ ] Play a full match on a normal connection: the server log has no `[MovementGuard]` lines.
- [ ] Use Lightning Dash, Quick Turn, Elastico and the tackle lunge repeatedly: no pull-backs.
- [ ] In Studio, set **File → Studio Settings → Network → Incoming Replication Lag** to 0.3 and
      play for two minutes: no pull-backs. If there are, raise `Tolerance` or `SlackStuds` in
      `SecurityConfig` before changing anything else.

**Kicking for movement is off by default** (`SecurityConfig.Movement.KickEnabled = false`). The
thresholds have not been tuned against real players, and a wrong kick is worse than a missed
cheat that was pulled back anyway. Turn it on once live logs show honest players rarely get
strikes.

### Known limits

- Movement is corrected after the fact, up to `SampleSeconds` (0.2 s) late. A cheater can still
  jitter inside the allowed budget (about 5 studs). Closing that fully needs server-simulated
  characters (Roblox's Server Authority mode), which is a whole-project change.
- Aim is client input by design. An aim assist cheat is not detectable here.
- Nothing stops a player from playing badly on purpose or sharing an account. Those are
  moderation problems, not code problems.

## 5. Performance checks

Budgets:

| Measure | Budget | Where to read it |
|---|---|---|
| Server service steps | under 4 ms per frame on average | Stats overlay "Server step", or a `[Performance]` warning in the server log |
| Server frame rate | 60 | **View → Developer Console → Server → ServerStats**, or `/console` in a live server |
| Client frame rate, mid-range phone | 30 or more | Stats overlay |
| Client frame rate, PC | 60 | Stats overlay |
| Particle bursts alive | 40 at most (hard cap) | Stats overlay "Effects" |
| Ping where play still feels fair | up to about 150 ms | Stats overlay |

Checks:

- [ ] With the most players you can start, "Server step" stays under 1 ms. The game logic is
      a few loops over at most 22 players, so more than that means a bug, not load.
- [ ] Open the **MicroProfiler** (Ctrl+F6 for the client; the server's is in the Developer
      Console under **MicroProfiler**). Each service step is labelled by name (`BallService`,
      `MovementGuardService` and so on).
- [ ] Trigger a goal and two Awakenings at once: "Effects" never passes 40 and the frame rate
      recovers within a second.
- [ ] On a slow device, or with the Studio emulator throttled, the overlay shows
      `(reduced)` after about 4 seconds under 28 FPS, and effects thin out.
- [ ] Play 5 full matches without leaving. Memory in the Developer Console (**Memory** tab)
      should level off, not climb every match. A steady climb means something is not being
      destroyed; the effect parts under the camera and `Workspace.Terrain` are the first
      place to look.

What was done for performance in this phase:

- Movement checks run 5 times a second, not every frame.
- Server step timing is measured and published once a second.
- Particle bursts have a hard cap, and sprint dust is skipped for far-away players.
- Effects reduce automatically on slow devices.
- Attributes are only written when their value changes (this was already the rule).

## 6. Device checks

Use the Studio **Device Emulator** first, then real devices. Emulation does not show real
performance or thumb reach.

| Device | Check |
|---|---|
| Small phone (for example 640 × 360) | Every button is reachable, nothing overlaps, the results screen and rewards card do not collide |
| Phone with a notch | Nothing important sits under the notch or the home bar |
| Tablet | Buttons are not tiny; the HUD scales up |
| PC, keyboard and mouse | Every key in the README controls table works |
| Gamepad | Every gamepad binding in the controls table works; menus have no gamepad navigation yet |
| Low-end Android (real device) | 30 FPS in a full match, or `(reduced)` appears and the frame rate holds |

## 7. Matchmaking and rejoin checks

These cannot be run in Studio: Studio servers are always in the Standalone role, and reserved
servers and teleports only exist in a published experience. You need the place published and
at least **two accounts on two devices** (or two Roblox clients). `Matchmaker.spec` covers the
grouping rules; everything else here is manual.

Set the place's maximum players to 22 first. To see server logs, open the Developer Console
(F9, or `/console` in chat) as the experience owner and switch to **Server**.

- [ ] Join normally: the scoreboard reads PRACTICE and the FIND MATCH button is shown. Scoring
      shows "PRACTICE GOAL" and gives no rewards.
- [ ] One player queues alone: the timer counts up and no match is made, however long they wait.
- [ ] Cancel: the button returns to FIND MATCH.
- [ ] Two players queue: about 30 seconds after the first one queued, both see MATCH FOUND and
      are teleported to the same server, on opposite teams.
- [ ] On the match server the countdown starts once both have arrived. The match plays, the
      results and rewards show, and both are returned to a lobby server about 8 seconds later.
- [ ] Two players queued on **different** lobby servers are still matched together. (Join
      different servers from the experience's Servers tab.)
- [ ] Rejoin: during a match, one player closes the game and reopens it. In the lobby the
      button reads REJOIN MATCH. Pressing it returns them to the same match, same team, with
      their goals still on the scoreboard and the clock still running.
- [ ] The rejoined player is paid once at full time, not twice.
- [ ] Abandon: leave a match, press ABANDON in the lobby, then FIND MATCH works again.
- [ ] Both players leave a match: after it would have ended, neither is offered a rejoin.
- [ ] With 22 accounts, or `MatchmakingConfig.FullSize` lowered to 2 for the test: a full queue
      makes a match within one tick (about 4 seconds), not after 30.
- [ ] Server log: no repeating `[Matchmaking]` warnings. One-off warnings mean a MemoryStore or
      teleport call failed and was retried.

If matches are never made, check in this order: the place is published and not private to
you alone; the server log for `[Matchmaking] could not reserve a server`; and that both
players really are in the Lobby role (the scoreboard reads PRACTICE).

## 8. Before a public test

- [ ] `MatchmakingConfig.Enabled` is true and `FullSize` is back to `GameConfig.TeamSize * 2` if you changed it.
- [ ] The place's maximum players is 22.
- [ ] `GameConfig.MinPlayersToStart` set for private servers (2 or more); it only applies to
      Standalone servers.
- [ ] `ProgressionConfig.Rewards.MinPlayersForRewards` is 2 or more.
- [ ] Sections 1 to 7 pass.
- [ ] Stand-in sounds and animations replaced, or accepted for the test (README, Phase 5).
- [ ] A soak test: two or more real players, 30 minutes, no server errors, no `[Performance]`
      warnings, `[MovementGuard]` warnings only for the people who were cheating on purpose.
- [ ] DataStore names in `ProgressionConfig.Data` are final. Changing them later starts every
      player from zero.
