# JANEWAY_ENVIRONMENT_STACK

Janeway runs a PDDL plan on a robot, simulated or real, as three containers:

| # | Container | Service | Repo (submodule) |
|---|---|---|---|
| 1 | Task Executive: Janeway's planner, dispatcher and monitor. No ROS | `eaas` | [Janeway-S3E-Integration](https://github.com/Barak-Horowitz/Janeway-S3E-Integration) (`janeway/`) |
| 2 | Task Executive ROS Translator: the ROS bridge, the robot adapter and the sensor, on ROS 2 Humble | `janeway_ros` | [Janeway_ROS_Nodes](https://github.com/Barak-Horowitz/Janeway_ROS_Nodes) (`janeway-ros/`) |
| 3 | Environment: the robot and its world | `env` | one per environment, in `envs/`. The lab's Gazebo cell: [CLAIR-LAB-JANEWAY-SIM](https://github.com/Barak-Horowitz/CLAIR-LAB-JANEWAY-SIM) (`envs/lab/`) |

`compose.yml` holds containers 1 and 2; `envs/<env>.compose.yml` adds an environment.
[CONTRACTS.md](CONTRACTS.md) states what each container sends and expects, and how to add an
environment.

## Prerequisites

- **Docker** with Compose v2 (`docker compose version`), and your user in the `docker` group
  (`sudo usermod -aG docker $USER`, then log in again).
- **About 40 GB of free disk** for the images and the SAM 3 weights.
- **For the GPU (the lab cell): the NVIDIA driver and the NVIDIA Container Toolkit.** Install
  the toolkit by [NVIDIA's guide](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html),
  then:
  ```bash
  sudo nvidia-ctk runtime configure --runtime=docker
  sudo systemctl restart docker
  docker run --rm --gpus all nvidia/cuda:12.8.0-base-ubuntu22.04 nvidia-smi   # must list the GPU
  ```
- **A Hugging Face token** (read access) from an account that has accepted the
  [facebook/sam3](https://huggingface.co/facebook/sam3) licence. The lab cell downloads SAM 3 with it.
- **[lazydocker](https://github.com/jesseduffield/lazydocker)**, optional: `scripts/up.sh` opens
  it to show the containers and their logs. Its install script puts it in `~/.local/bin`, which
  must be on `PATH`.

## Setup

```bash
git clone --recursive https://github.com/Barak-Horowitz/JANEWAY_ENVIRONMENT_STACK.git
cd JANEWAY_ENVIRONMENT_STACK
echo "HF_TOKEN=<token>" > .env && chmod 600 .env    # git-ignored: never commit it
```
To update later: `git pull && git submodule update --init --recursive`, then start with `--build`.

## Running

All from the stack's top directory.

1. **Start** the stack with an environment:
   ```bash
   scripts/up.sh lab              # with the GPU
   scripts/up.sh lab --laptop     # without one: slow, for wiring checks only
   ```
   The environment's name comes first, without dashes. `--build` rebuilds the images (the first
   start builds them anyway); `--no-view` skips lazydocker. Quitting lazydocker (`q`) leaves the
   stack running. For the Gazebo window on a WSLg laptop: `LAB_GUI=true scripts/up.sh lab --laptop`.
2. **Wait** until the environment's log shows `ready: /lab_skills/execute`.
3. **Send a task**, by its plan file:
   ```bash
   scripts/send_plan.sh envs/<env>/janeway_task/<task>_plan.txt
   ```
   The domain and the problem are taken from the plan's folder. `JANEWAY_URL` sets Janeway's
   address (default `http://localhost:8000`).
4. **Stop** everything: `scripts/down.sh`. The SAM 3 weights stay in their volume.

## Watching

| Port | What |
|---|---|
| `8000` | Janeway's HTTP API (`/execute-pddl`, `/violations`) |
| `9004` | Janeway's plan visualization |
| `8090` | The belief view: the sensor's belief against the truth |
| `8080` | The environment's cameras (the lab: web_video_server) |

On a remote machine, forward them over SSH:
`ssh -L 8000:localhost:8000 -L 9004:localhost:9004 -L 8090:localhost:8090 -L 8080:localhost:8080 <user>@<host>`.

A shell with ROS in container 2: `docker compose -f compose.yml exec janeway_ros bash`
(janeway-ros's README lists checks to run there).

## Troubleshooting

| Message | Fix |
|---|---|
| `pull access denied for eaas` (or `janeway-ros`, `janeway-env-lab`) | Harmless: Compose tries a pull before it builds the local image |
| `no space left on device` | Free disk: `docker builder prune -af` and `docker image prune -f` |
| `could not select device driver "nvidia" with capabilities: [[gpu]]` | The NVIDIA Container Toolkit is missing or not configured: see Prerequisites |
| `lazydocker is not installed` | Install it, or put `~/.local/bin` on `PATH` |
| `no envs/<name>.compose.yml` | The first argument of `up.sh` is the environment's name, e.g. `lab` |
| The environment never shows `ready` | `docker compose -f compose.yml -f envs/<env>.compose.yml logs env` |

## More

- [CONTRACTS.md](CONTRACTS.md): what each container sends and expects.
- [LAB_GAZEBO_PLAN.md](LAB_GAZEBO_PLAN.md): how the stack was built for the lab cell, and its open issues.
- `janeway/INTERFACES.md`: Janeway's ports, endpoints and the `/eaas/*` topics.
- Each container's repo has its own README.
