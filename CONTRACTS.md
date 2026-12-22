# Contracts between the containers

The stack runs three containers. Each section below says what one container expects and what
it sends. Containers 1 and 2 are fixed; container 3, the environment, is swappable, and any
environment that meets the contract in section 3 works without changes to the other two.

```
 1. Task Executive        ◀── HTTP / WebSocket ──▶   2. Task Executive       ◀── ROS 2 ──▶   3. Environment
    (service eaas, no ROS)                              ROS Translator                         (service env)
                                                        (service janeway_ros)
```

The internals of container 1 (every endpoint, telemetry message and setting) are in
[janeway/INTERFACES.md](janeway/INTERFACES.md). This file covers what crosses a container
boundary.

## Conventions

- **Times** are wall-clock epoch seconds (`time.time()`), the dispatcher's clock.
- **ROS messages** on `/eaas/*`, `/sim/*`, `/s3e/*` and `/robot_adapter/*` are `std_msgs/String`
  holding JSON.
- **State variables** are named `<object>.<predicate>` after the PDDL problem (pddl_to_sp):
  - a predicate with one argument gives a boolean variable per object, values `false`/`true`;
  - a predicate with two arguments gives a multi-valued variable per object, whose values are
    the objects of the second argument's type, and `false` when none holds;
  - a predicate with no argument gives no variable.
- **Events**: each action gives `<action>_<n>_start` and `<action>_<n>_end`. The plan also has
  the synthetic events `start`, `end` and `end-goal`. Which events are an action's start or end
  is read from the plan, never from the name.
- **One confirmer per event**: each start and each end is reported to the dispatcher exactly once.

## 1. Task Executive (`eaas`)

Kirk, the dispatcher, the forwarding agent, the monitor and telemetry. Runs with
`ENABLE_ORACLE=0` (state and uncontrollable ends come from outside) and `AGENT_MODE=forward`
(commands go out to the robot instead of being confirmed inside).

**Expects**

| From | Endpoint | Payload | Meaning |
|---|---|---|---|
| you | `POST :8000/execute-pddl` | multipart: `domain`, `problem`, and `plan` (text) or `plan_file` | Start a mission |
| container 2 | `POST :9000/executions` | `{"executions": [{"event": str, "execution_time": float, "is_controllable": bool}]}` | A start or controllable end done by the robot (`is_controllable: true`), or an observed uncontrollable end (`false`) |
| container 2 | `POST :9003/observe-state-update` | `{"<variable>": value, ...}` | Observed values, changed ones only |

**Sends**

Telemetry on the WebSocket `:8002/ws`, envelope `{"type", "timestamp", "source", "data"}`:

| `type` | When | `data` |
|---|---|---|
| `state_plan` | At the start of a mission and after every replan, before the plan's first command | `{resume, executedEvents: [{event, time}], features: [{variable, values, initial}], plan}` |
| `command` | Once per start and per controllable end to execute | `{event, verb, dispatch_time, activity_name, activity_args: [{name, value}]}` |
| `execution` | After each confirmed or observed event | `{agent_id, event, verb, time, controllable, activity_name, activity_args, plan_version, cycle_seq, batch_index}` |
| `plan` | When the dispatcher loads a plan | `{agent_id, node_count, edge_count}` |

For you: `GET :8000/violations` (server-sent events: violations, replans, mission status) and
the plan graph on `:9004`.

**Ports**: `8000` and `9004` are published. `8002`, `9000` and `9003` are reached by container 2
over the compose network as `eaas:<port>`.

## 2. Task Executive ROS Translator (`janeway_ros`)

ROS 2 Humble. Four nodes: `eaas_bridge`, `robot_adapter`, `s3e_node` and `belief_view`.

**Settings**: `JANEWAY_HOST` (default `eaas`), `ROS_DOMAIN_ID` (the same as the environment's),
`FASTRTPS_DEFAULT_PROFILES_FILE=/ros_common/fastdds_udp.xml` (Fast DDS over UDP only).

**Expects**
- From container 1: the telemetry WebSocket and the two endpoints above.
- From container 3: the action server `/lab_skills/execute`, and in simulation `/sim/truth`
  (section 3).

**Sends**
- To container 1: execution reports and state updates, as in section 1.
- On ROS:

| Topic / action | Publisher | Payload |
|---|---|---|
| `/eaas/events` | bridge | every telemetry message, as received |
| `/eaas/plan` | bridge | each `state_plan` message. Latched: depth 1, transient-local, reliable; subscribers must be transient-local too |
| `/lab_skills/execute` (goals) | robot_adapter | `action: "(<action> <item>)"`, `target_xy: []` |
| `/robot_adapter/results` | robot_adapter | `{event, action, status, success, message, held}` per goal (debug) |
| `/s3e/belief` | s3e_node | `{capture_time, probability_distribution: {"<variable>": [[value, probability], ...] \| null}}` per frame |
| `/eaas/execution_reports` | robot_adapter, s3e_node | `{event, execution_time, is_controllable}`; the bridge POSTs it to `:9000/executions` |
| `/eaas/state_updates` | s3e_node | `{"<variable>": value, ...}`; the bridge POSTs it to `:9003/observe-state-update` |

**The robot adapter**, for each `command`, using the latched plan:
- An action's start: sends the goal `(<activity_name in lower case> <item>)`, where `<item>` is
  the value of the command argument named by `item_arg` (`robot_adapter/config/robot_adapter.yaml`).
  When the goal is accepted, it reports the start (`is_controllable: true`).
- A controllable end: reports it once that action's goal has succeeded.
- Any other command (`start`, `end`, `end-goal`): reports it at once.
- A rejected or failed goal is logged at ERROR; nothing is reported, so the mission waits.
- With no action server, goals are held and sent when it appears.

**The sensor** (`s3e_node`):
- Posts the variables whose most likely value changed.
- Reports an uncontrollable action's end (`is_controllable: false`, `execution_time` = the frame's
  capture time) once all its end effects hold. After the action's upper bound it stops waiting,
  as the dispatcher does.

**Ports**: `8090`, belief_view (belief vs truth).

## 3. Environment (`env`)

The swappable container. The lab's Gazebo cell is `envs/lab`.

**Must provide**
1. **The action server `/lab_skills/execute`**, type `lab_skills_msgs/action/ExecuteAction`:

   | Part | Fields |
   |---|---|
   | Goal | `string action`: `(<action> <item>)`, the domain's action name in lower case and one item. `float64[] target_xy`: put-on-table only; empty means the environment chooses |
   | Result | `bool success`, `string message`, `string held` (the item in the gripper, `""` when empty) |
   | Feedback | `string phase` |

   The `lab_skills_msgs` package must be identical to `janeway-ros/lab_skills_msgs`: the same
   package name and the same `.action` file, or the action won't match over DDS. A new
   environment copies it unchanged.
2. **`/sim/truth`**, in simulation only, when `FULLY_OBSERVABLE_STATE=true`:
   `{"time": float, "state": {"<variable>": value, ...}}`, on every change and at least every
   second. The variables are the plan's `features` from the latched `/eaas/plan`: this is the
   one place an environment reads the plan. A real cell publishes no truth.
3. **Camera images** (`sensor_msgs/Image`), for the image-based sensor. The lab publishes
   `/lab_camera/image` (fixed camera) and `/camera/camera/color/image_raw` (wrist camera).
4. **The PDDL task** in the environment's repo, `janeway_task/`: `domain.pddl`, plus a
   `<task>_problem.pddl` and `<task>_plan.txt` per task.
   - Action names must be ones the action server executes, and object names the
     environment's item names.
   - Predicate names must be the ones the truth reports, and every predicate needs an argument.
   - Uncontrollable actions are marked with a `;uncontrollable` line before them.

**Expects**
- Goals on `/lab_skills/execute`.
- In simulation, the latched `/eaas/plan`.

**Settings**: `ROS_DOMAIN_ID` (the same as container 2's) and `FULLY_OBSERVABLE_STATE`, plus its
own (the lab: `LAB_SCENE`, `LAB_GUI`, `HF_TOKEN`).

**Ports** (the lab): `8080`, web_video_server (the cameras in a browser).

## ROS between containers 2 and 3

- Both are on the compose project's network with the same `ROS_DOMAIN_ID`.
- No `network_mode: host`. With a shared IP, Fast DDS would try shared memory between the
  containers: topics would be listed, but no data would arrive.
- Container 2 is UDP-only, so all traffic between 2 and 3 is UDP. The environment keeps Fast
  DDS's defaults, shared memory inside itself (camera images) and UDP to container 2.

## Adding an environment

1. Implement section 3 in its own repo, with `lab_skills_msgs` copied from janeway-ros.
2. Add the repo as a submodule at `envs/<env>/`, and a compose file `envs/<env>.compose.yml`
   with one service named `env`.
3. Start it with `scripts/up.sh <env>`.
