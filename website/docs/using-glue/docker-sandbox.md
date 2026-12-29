# Docker Sandbox

Run workspace tools and shell commands inside an ephemeral Docker container for isolation. When the Docker runtime is active, `bash`, `grep`, background shell jobs (`ShellJobManager`), and file tools (`read_file`, `write_file`, `edit_file`, `list_directory`, `glob`) all route through the container using mapped workspace paths.

## Enable

Select `docker` as the active runtime in `~/.glue/config.yaml` and configure any container options under `docker:`:

```yaml
# ~/.glue/config.yaml
runtime: docker

docker:
  image: "ubuntu:24.04" # default image
  shell: "sh" # shell inside the container
  fallback_to_host: true # fall back to host if Docker unavailable
  mounts:
    - "/home/me/project:/workspace:rw"
```

Or select it via environment variable:

```bash
export GLUE_RUNTIME=docker
```

::: info Legacy toggle
The older `docker.enabled: true` YAML key and `GLUE_DOCKER_ENABLED=1` environment variable remain supported as a fallback when `runtime` / `GLUE_RUNTIME` is not explicitly set.
:::

## Mount Syntax & Workspace Mapping

Mounts follow Docker's `-v` syntax, and Glue maps host workspace paths to their mounted container paths so file tools, `grep`, `bash`, and background jobs all see a consistent working directory:

| Spec                            | Result                              |
| ------------------------------- | ----------------------------------- |
| `/host/path`                    | Read-write, same container path     |
| `/host/path:/container/path`    | Read-write, explicit container path |
| `/host/path:ro`                 | Read-only, same container path      |
| `/host/path:/container/path:ro` | Read-only, explicit container path  |

::: info Note
If Docker is selected but unavailable (e.g. daemon not running), Glue falls back to host execution when `docker.fallback_to_host` is `true` (the default). Set `fallback_to_host: false` to fail loudly instead.
:::

## See also

- [Runtimes](/docs/advanced/runtimes) — runtime precedence and cloud sandboxes
- [DockerConfig](/api/shell/docker-config)
- [DockerExecutor](/api/shell/docker-executor)
- [ExecutorFactory](/api/shell/executor-factory)
