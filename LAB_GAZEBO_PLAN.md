# Plan: Janeway on the lab's Gazebo cell (three containers, four repos)

## Context
Janeway's robot side is now fully behind the four `/eaas/*` ROS topics (INTERFACES.md):
`AGENT_MODE=forward` sends commands out, and `ENABLE_ORACLE=0` takes state and
uncontrollable ends from outside. Today `s3e_ros` stands in for that side:
`robot_sim_node` (robot), `world_sim_node` (imagined truth), and `s3e_node` (noisy sensor).

The next step is a real simulated world, the lab's Gazebo cell
(github.com/CLAIR-LAB-TECHNION/physAI-arm-ex). It has a UR5e, an RG6 gripper, a RealSense
camera, and a skill server that performs `(pick-up X)`, `(put-on-table X)` and
`(put-in-basket X)`. Later, S3E reads its camera images.

This milestone goes as far as the robot adapter, with the truth taken from Gazebo. S3E on
images is the next milestone; the S3E source isn't chosen yet.

## The layout: three containers, two contracts

```
 1. eaas  (Janeway, no ROS)    2. janeway_ros  (ROS 2 Humble)    3. env: lab  (ROS 2 Humble)
 Kirk, dispatcher,             ros_bridge                        Gazebo Fortress, ros2_control
 forwarding agent,   ◀─HTTP/WS─▶ robot_adapter_node (local agent) ◀─ROS─▶ skill server (MoveIt, SAM 3)
 monitor, telemetry            s3e_node (local oracle/sensor)    gazebo_truth_node
                               belief_view
       not swappable                not swappable                    swappable
```

- **Contract 1 ↔ 2 (unchanged):** HTTP and WebSocket. Container 2 reaches Janeway by its
  compose service name: `ws://eaas:8002/ws`, `http://eaas:9000`, `http://eaas:9003`,
  `http://eaas:8000`. These are launch parameters, so no code changes.
- **Contract 2 ↔ 3 (new; every environment must provide it):**
  - **The action server** `/lab_skills/execute`, of type `lab_skills_msgs/action/ExecuteAction`.
    - Goal: `action: "(pick-up red-block)"`.
    - Result: `success`, `message`, `held`. Feedback: `phase`.
  - **Camera images** (`sensor_msgs/Image`). In the lab these are `/lab_camera/image` (fixed)
    and `/camera/camera/color/image_raw` (wrist). S3E uses them in the next milestone.
  - **`/sim/truth`** `{time, state: {var: value}}`, in simulation only.
    - Variable names follow Janeway's convention `<object>.<predicate>` (pddl_to_sp), e.g.
      `red-block.on-table: true`.
    - The variables to publish come from the plan's `features` on the latched `/eaas/plan`.
      This is the one place the environment reads the plan, in simulation only: a real cell
      has no truth to publish.
- **Where code lives:** anything that only works with one environment goes in that
  environment's repo and container. `robot_adapter_node` is generic.
- **The PDDL task belongs to the environment.** The adapter's `(pick-up red-block)` and the truth
  node's `red-block.on-table` only work if the domain's action and predicate names match what
  the environment understands. So the domain, problem and plan files live in the env repo
  (`janeway_task/`) and are submitted from there, not from `janeway/examples`.
- **Swapping an environment** means changing one submodule and one compose file in the stack
  repo. Containers 1 and 2 stay as they are.

## Repositories: one per container, plus a stack repo

| Repo | Builds | Contents | Status |
|---|---|---|---|
| **janeway** | container 1 | Kirk, pykirk, robust-execution, server.py, Dockerfile | exists; `ros_bridge/` and `s3e_ros/` move out (below) |
| **janeway-ros** (new) | container 2 | `ros_bridge`, `s3e_ros`, `robot_adapter` (new), `lab_skills_msgs` (the 2 ↔ 3 contract), Dockerfile, launch | new; created from janeway's two folders, keeping their git history |
| **physAI-arm-ex fork** | container 3 | the lab code (upstream's `solution` branch, which is the fork's `main`) plus `docker/Dockerfile`, `docker/start.sh`, `src/lab_truth/` (gazebo_truth_node), `janeway_task/` (the PDDL domain, problems and plans) | user's fork of the lab repo |
| **janeway-stack** (new) | — | the three repos as submodules, the compose files, `ros_common/fastdds_udp.xml`, `scripts/` (up, send_plan, down), the contracts doc, this plan | new |

The names above are short names. The GitHub repos (github.com/Barak-Horowitz/…) are:
janeway = `Janeway-S3E-Integration`, janeway-ros = `Janeway_ROS_Nodes`,
physAI-arm-ex fork = `CLAIR-LAB-JANEWAY-SIM`, janeway-stack = `JANEWAY_ENVIRONMENT_STACK`.

**janeway-stack layout:**
```
janeway/                 submodule → container 1
janeway-ros/             submodule → container 2
envs/lab/                submodule → physAI-arm-ex fork → container 3
compose.yml              services eaas (build: ./janeway) and janeway_ros (build: ./janeway-ros)
envs/lab.compose.yml     service env (build: ./envs/lab, dockerfile docker/Dockerfile)
ros_common/fastdds_udp.xml
scripts/up.sh            docker compose -f compose.yml -f envs/<env>.compose.yml up, then lazydocker
scripts/send_plan.sh     POST a <task>_plan.txt, its problem and domain to :8000/execute-pddl
scripts/down.sh          docker compose down, the environment's container included
CONTRACTS.md             contract 1 ↔ 2 (points at janeway's INTERFACES.md) and contract 2 ↔ 3
```
- **Getting started anywhere** is `git clone --recursive <stack>`, then `scripts/up.sh lab`.
- **The submodule commits pin** a combination of the three repos that is known to work.
  Updating one is a commit in the stack repo.
- **When several `-f` files are merged into one compose project,** all their services share one network.
- **janeway keeps its own `docker-compose.yml`** for running it alone, as today.

**Decisions this split forces:**
- **Who owns `lab_skills_msgs`:** janeway-ros, because the consumer defines what every
  environment must implement.
  - The lab fork already has the same package. Both copies must stay identical: same
    package name and same `.action` file, or the action won't match over DDS.
  - A new environment copies it from janeway-ros.
- **The truth node doesn't use `s3e_ros.plan_model`.** It names facts with the
  `<object>.<predicate>` convention instead, so the env repo needn't depend on janeway-ros code.
  - Check when implementing that `SimEstimator` and `belief_view` ignore truth keys that aren't plan features.
- **Nested submodules:** janeway itself has submodules. `enterprise` comes from GitLab
  mit-mers; `pykirk`, `pddl_to_sp` and `robust-execution` are GitHub forks.
  - All of them, and the stack's own three, are public and use HTTPS URLs, so
    `clone --recursive` on a new machine needs no SSH key.
  - To push over SSH anyway: `git config --global url."git@github.com:".pushInsteadOf "https://github.com/"`.

**Moving `ros_bridge` and `s3e_ros` out of janeway, in order:**
1. **Create janeway-ros with their history.** For example,
   `git subtree split --prefix=ros_bridge` and `--prefix=s3e_ros`, merged into the new repo;
   or `git filter-repo --path ros_bridge --path s3e_ros` on a copy of janeway.
2. **Get the stack working end to end** (steps below).
3. **Only then delete the folders from janeway,** and update the docs that point at them:
   - the README "ROS 2 Bridge" section;
   - `ros_bridge/README.md`, which moves along with the code;
   - SIM_S3E_PLAN.md and INTERFACES.md.

   Until this step, both copies exist; edit only the janeway-ros one.

## Decisions made (user)
- **Runtime:** plain Docker and docker compose; no SLURM or Apptainer.
  - The GPU machine needs Docker plus the NVIDIA Container Toolkit.
  - The laptop (WSL, no GPU) is for wiring checks only.
- **Three containers, four repos**, as above.
- **Why Janeway is not in a Humble image:** eaas runs a bookworm-built Kirk on trixie, with
  bookworm's IPOPT libraries shipped and scoped to the Kirk process. This works around a
  segfault (Dockerfile:99-112, server.py:179-182). IPOPT backs the chance-constrained pSTN solver.
- **Planning domain:** adopt the lab's 3-action domain, made durative and uncontrollable.
- **The truth comes from Gazebo** (via `SimTruth`), not from `world_sim_node`.
  - The existing simulated estimator stays on top of it.
  - The truth node stays as the reference once S3E arrives.
- **Robot adapter:** the skill server's result is logged only. The end of an uncontrollable
  action comes from the sensor, as the contract says.

## Facts that constrain the design (from the code)
- **The lab sim:** Ubuntu 22.04 + Humble + Ignition Fortress. It uses `ign gazebo`,
  `ign_ros2_control` and `ros-humble-ur-description` (`launch/sim.launch.py`, `run/setup.sh`).
  - Its packages are `lab_replica` and `lab_skills_msgs`.
  - On upstream's `main` the skills raise `NotImplementedError`; on `solution` they work.
    The two branches share no history. The fork's `main` is upstream's `solution`.
  - The skill server starts MoveIt (`move_group`) itself; `sim.launch.py` doesn't.
  - The action goal also has `target_xy` (put-on-table only); empty means the free spot
    nearest to where the item was picked up. The adapter leaves it empty.
  - The launch arg `gui:=false` runs the sim without a window.
- **The skill server** (`scripts/skill_server.py --sim`):
  - runs one action at a time (a lock);
  - returns home after each action;
  - loads SAM 3 (CUDA, or a slow CPU fallback). So the GPU goes to container 3.
- **The ground truth:** `lab_replica/tamp/sim_truth.py: SimTruth(node).facts()`.
  - It returns the facts `("on-table", X)`, `("in-basket", X)`, `("robot-gripping", X)` and `pddl.EMPTY`.
  - Its sources are `/lab/model_poses`, `/rg6/grip_detected` and `/joint_states`.
  - `facts()` spins its own node for about 1 s, so give it its own node in a worker thread.
- **pddl_to_sp names a variable `<arg0>.<pred>`** (`pddl_to_sp/src/populate.py:66-90`).
  - Predicates with one argument become booleans.
  - **It skips predicates with no argument**, so the lab's `(robot-gripper-empty)` would get no variable.
  - So the durative domain gives it an argument: `(robot-gripper-empty ?r - robot)`, with one
    `ur5e - robot` object, which gives `ur5e.robot-gripper-empty`. pddl_to_sp is unchanged.
- **`robot_sim_node`** (`s3e_ros/s3e_ros/robot_sim_node.py`) is the pattern for the adapter:
  act on `command` only, and confirm on `/eaas/execution_reports`.
- **`s3e_node` and `belief_view` already read `/sim/truth`.**
- **`s3e_ros/launch/sim.launch.py` always starts `world_sim`,** so container 2 needs a launch without it.
- **Container 2 builds on Humble:**
  - `ros_bridge` and `s3e_ros` use only `websockets.connect`/`ConnectionClosed`, `aiohttp.ClientSession`/`ClientTimeout`, `np.random.default_rng`, `np.array` and `np.exp`;
  - aiohttp and numpy come from Ubuntu 22.04's packages (aiohttp 3.8, numpy 1.21);
  - websockets comes from pip (13.1): Ubuntu's 9.1 fails on Python 3.10 (`the *loop* parameter was removed from Lock()`);
  - no Python 3.11+ features.
- **janeway's `docker-compose.yml`** doesn't pass `AGENT_MODE` through. The stack's compose
  file sets it itself.
- **Times:** everything stays wall-clock (`time.time()`).
  - Gazebo running slower than real time only stretches the action durations.
  - So the PDDL bounds must be wide and set from measured runs.
- **ROS between containers:**
  - Both ROS containers sit on the compose project's network and use the same `ROS_DOMAIN_ID`.
  - DDS discovers peers by multicast, then sends data over unicast UDP.
  - Don't use `network_mode: host`: Fast DDS would then try shared memory across containers. Topics would show in `ros2 topic list`, but no data would arrive.

## Steps

### 0. Prerequisites (user)
- **Repos:**
  - copy physAI-arm-ex into the fork, with upstream's `solution` as the fork's `main`;
  - create empty janeway-ros and janeway-stack repos.
- **SAM 3:** accept the `facebook/sam3` licence on Hugging Face and make a read token.
- **GPU machine:** check that Docker works with the NVIDIA Container Toolkit
  (`docker run --rm --gpus all nvidia/cuda:12.8.0-base-ubuntu22.04 nvidia-smi`).
  Also note how to reach it for port forwarding.

### 1. Repo scaffolding
- **janeway-ros:** created from janeway's `ros_bridge/` and `s3e_ros/` with their history.
  Then copy `lab_skills_msgs` in from the lab fork.
- **janeway-stack:** add the three submodules, at the paths in the layout above.

### 2. Container 3 alone: the lab environment (lab fork)
- **`docker/Dockerfile`:**
  - `FROM osrf/ros:humble-desktop`;
  - the apt packages from `run/setup.sh` and the README's simulation line (`ros-humble-ros-gz-sim`,
    `ros-humble-ign-ros2-control`, …; `docs/lab_setup.md` is gone on `solution`), plus `ros-humble-web-video-server` (to see the cameras in a browser on a headless machine);
  - a `.venv` (`--system-site-packages`) from `requirements.txt`;
  - `colcon build` of `src/`.
- **`docker/start.sh`:** `sim.launch.py` (`gui:=false` unless the GUI is asked for), then `skill_server.py --sim`.
  From step 4 on it also starts `gazebo_truth_node`.
- **`envs/lab.compose.yml` (stack):**
  - GPU reservation;
  - a Hugging Face cache volume and `HF_TOKEN`. The SAM 3 weights aren't baked into the image (gated licence);
  - a laptop override for the WSLg display (software rendering) that also drops the GPU reservation, since the laptop has no NVIDIA GPU.
- **Check (learning goal: the Gazebo concepts):**
  - `ros2 topic list` in the container shows the contract's topics and action.
  - A hand-sent `ros2 action send_goal /lab_skills/execute lab_skills_msgs/action/ExecuteAction "{action: '(pick-up red-block)'}"` succeeds.
  - **Measure each action's duration** on the GPU. This sets the PDDL bounds and the deadline.

### 3. The lab's PDDL task (user writes it; can run in parallel with step 2)
- `janeway_task/domain.pddl`, plus one problem and plan pair per task, e.g.
  `two_blocks_problem.pddl` and `two_blocks_plan.txt` (lab fork):
  - durative `pick-up`, `put-on-table` and `put-in-basket`, marked `;uncontrollable`;
  - bounds and deadline from step 2;
  - object names = the lab item names (`red-block`, …, `config/items.yaml`);
  - the gripper-empty arity decision (see above);
  - which effects are `at start` vs `at end`, compared with what the truth shows during
    motion. For example, `SimTruth` drops `on-table` only once the item is gripped;
  - if laptop runs are wanted: a laptop problem with wider bounds, because the laptop sim runs
    slower than the GPU machine's.
- **Check:** `scripts/sp_summary.py` (janeway) shows the expected variables (`red-block.on-table`, …), and Kirk accepts the plan.

### 4. `gazebo_truth_node` (lab fork, `src/lab_truth`)
- Run `SimTruth` on its own node, in a worker thread.
- **The variables come from the plan's `features` on the latched `/eaas/plan`** (simulation only,
  the one place the environment reads the plan; no predicate is hardcoded).
  - A boolean `<object>.<predicate>` is true when `(predicate object)` holds, or the argument-less
    `(predicate)`: `(robot-gripper-empty)` gives `ur5e.robot-gripper-empty`.
  - A multi-valued one is the value `v` of `(predicate object v)`, else false.
- Publish `/sim/truth` on change and at least every second.
- **The switch:** the env var `FULLY_OBSERVABLE_STATE`. `start.sh` defaults it to false; the stack's
  compose file sets it to true.
- `/sim/disturb` isn't supported. To disturb, move objects in Gazebo (`ign service … set_pose`).
- **Check:** `ros2 topic echo /sim/truth` shows `red-block.on-table: true`. After the
  hand-sent pick-up, it shows `red-block.robot-gripping: true`. No Janeway is needed for this.

### 5. Container 2: Janeway's ROS side (janeway-ros)
- **The new package `robot_adapter`**, with `robot_adapter_node` (replaces `robot_sim_node`):
  - **It reads the plan** (the latched `/eaas/plan`, `s3e_ros.plan_model`): a command is an
    action's start or end only if the plan lists it as one. Janeway broadcasts the plan before
    it dispatches. A command before any plan is logged at ERROR and not confirmed.
  - **A synthetic event** (`start`, `end`, `end-goal`; any command the plan doesn't list as an
    action's start or end): confirm it at once. `activity_name` doesn't separate them: `start`
    has none, but `end` and `end-goal` carry `GLOBAL_GOAL`.
  - **An action's `_start`:**
    1. Build `(<activity_name lower-case> <item arg>)`. Which argument is the item comes from
       config; check the executive's parser for case.
    2. Send the goal.
    3. When the goal is accepted, publish `{event, execution_time: time.time(), is_controllable: true}`.
  - **A controllable `_end`** (none in this domain): confirm it when that action's goal finishes.
  - **The result:** log it, and publish it on `/robot_adapter/results` (debug).
  - **A goal that is rejected or fails:** log it at ERROR. Nothing is sent to Janeway yet.
  - **No action server:** log it and keep waiting; don't crash.
- **`Dockerfile`:** `FROM ros:humble-ros-base`, plus `python3-aiohttp`, `python3-numpy` and
  websockets from pip (see "Container 2 builds on Humble"). Then `colcon build` of `ros_bridge`,
  `s3e_ros`, `robot_adapter` and `lab_skills_msgs`.
- **`launch/janeway_ros.launch.py`:** the bridge, with URLs from the env var `JANEWAY_HOST`
  (default `eaas`), plus `robot_adapter_node`, `s3e_node` and `belief_view`.
  - `s3e_node` and `belief_view` reuse their sections of `s3e_ros/config/sim.yaml`.
  - `belief_view`'s `janeway_url` is overridden to `http://eaas:8000`.
- **`compose.yml` (stack):**
  - eaas with `ENABLE_ORACLE=0` and `AGENT_MODE=forward`, and the ports for you;
  - janeway_ros with port 8090 published;
  - `ros_common/fastdds_udp.xml` (UDP only) mounted into janeway_ros, with
    `FASTRTPS_DEFAULT_PROFILES_FILE` pointing at it, and the same `ROS_DOMAIN_ID` as the env.
  - Container 2 only: its traffic is small JSON, and being UDP-only it makes all traffic
    between containers 2 and 3 UDP, whatever the networking. The env keeps shared memory for
    its own camera images (the fixed camera: 1280×720 RGB at 5 Hz).
- **Check:** the bridge logs `WebSocket connected`. From container 2,
  `ros2 action list` shows `/lab_skills/execute` (container 3), and `ros2 topic echo /sim/truth`
  prints data, so ROS works across the containers.

### 6. End to end
- `scripts/up.sh lab`.
- `scripts/send_plan.sh envs/lab/janeway_task/two_blocks_plan.txt` submits the env's task through `POST :8000/execute-pddl`.

### 7. Clean-up in janeway
- Delete `ros_bridge/` and `s3e_ros/` from janeway, and update its docs, as described under
  "Moving `ros_bridge` and `s3e_ros` out of janeway".

### Docs
- **janeway-stack `README.md`:** clone, up, and view, on the laptop and on the GPU machine.
- **`CONTRACTS.md`:** contract 2 ↔ 3 written out for anyone adding an environment: the action, the
  image topics, the `/sim/truth` naming, and the `lab_skills_msgs` copy rule.
- **janeway-ros and the lab fork:** each README covers building and running its container alone.
- **janeway INTERFACES.md:** point the robot side to janeway-stack's CONTRACTS.md, and document the
  `eaas` service-name URLs.
- No dates in the docs.

## Verification
1. **Container 3 alone:** a hand-sent `(pick-up red-block)` succeeds, and `/sim/truth` follows it.
2. **Across containers:** from container 2, `ros2 action list` shows `/lab_skills/execute`.
   `ros2 topic hz /lab_camera/image` shows frames arriving.
3. **Viewing on the GPU machine:** `ssh -L` for :8000, :9004 (the plan graph), :8090 (belief
   vs truth) and the web_video_server port (cameras).
4. **The full mission:** submit the lab plan, then check:
   - the adapter log: each `_start` → a goal → a start report;
   - `s3e_node`: each `_end` reported when the belief shows the end effects;
   - `generated_plans/dispatcher.log`: the mission `completed`;
   - `curl -N :8000/violations`: no violations;
   - the camera: the items are in the basket.
5. **A failure:** move an item away in Gazebo mid-mission.
   - **Expected only if** the move breaks a causal link that is active at that moment: the
     truth changes, `s3e_node` posts the state, and the monitor flags the link (a replan).
   - **If the move makes a skill fail instead, the mission hangs.** That's parked issue P2;
     don't treat it as a bug in this milestone.
6. **Swapping:** with container 3 stopped, containers 1 and 2 still start cleanly. The
   adapter logs that no action server is there, and doesn't crash.
7. **A fresh machine:** `git clone --recursive <stack>`, then `scripts/up.sh lab`, works with no other setup
   beyond the prerequisites.

## Parked (decide once the environments are set up)
- **P1. Start and end reports don't match what the robot is doing.**
  - The dispatcher already waits for every confirmation before enabling successors, so this
    is not a dispatcher bug. The reports it receives are early.
  - **The end, compared with the robot:** `s3e_node` reports `pick-up_N_end` when
    `robot-gripping` becomes true, while the skill still lifts and returns home
    (`return_home=True`).
  - **The next start:** the skill server accepts every goal at once
    (`goal_callback=… ACCEPT`), but runs goals one at a time behind a lock. So an adapter that
    reports the start on acceptance reports it before the arm is free.
  - **Options:**
    - the adapter reports the start only when the skill begins (its first `phase` feedback);
    - the adapter holds the next goal until the previous one finishes;
    - or the action's end matches the skill's end (`--no-home`, or the return home counted
      as part of the action).
- **P2. A failed action hangs the mission.**
  - A failed skill means the end effects never show, so `s3e_node` never reports the end.
    The dispatcher has no timeout.
  - Proposed: no end by the upper bound (plus grace) counts as a failure, which leads to a
    replan, not to waiting forever. This needs a Janeway change, in the dispatcher or the
    monitor. It is the same as the S3E sim's "overdue uncontrollable ends".
  - Related: on a replan, nothing tells the robot. The skill server rejects cancels, so the
    current action runs to completion.
- **P3. Image time stamps (next milestone).** Gazebo stamps images with simulated time.
  S3E's `capture_time` must be wall-clock, using the time the frame arrives, as the lab code does.
- **P4. GPU memory (next milestone).** SAM 3 (container 3) and S3E's vision-language model
  (container 2) share one GPU.
- **P5. The contract is named after the lab** (`lab_skills_msgs`, `/lab_skills/execute`). There
  are also two copies of the message package. Decide whether the name stays before a second
  environment exists.
