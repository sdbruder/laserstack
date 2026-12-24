#!/usr/bin/env python3
"""Laser Stack MCP server (stdio, JSON-RPC 2.0).

The server is a thin adapter: it calls the `laser` script for the machine
readable output (`laser list --json`, `laser status --json`, `laser diagnose
--json`) and for the commands that change the stack. It uses only the Python
standard library, so installing it needs nothing but python3.
"""

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

SERVER_NAME = "laserstack"
SERVER_VERSION = "1.0.0"
SUPPORTED_PROTOCOLS = ("2025-06-18", "2025-03-26", "2024-11-05")
DEFAULT_PROTOCOL = SUPPORTED_PROTOCOLS[0]
DEFAULT_TIMEOUT = 60
UP_TIMEOUT = 600
RUN_TIMEOUT = 600
MAX_OUTPUT = 200_000

KNOWN_SERVICES = (
    "mysql",
    "mariadb",
    "postgres",
    "redis",
    "valkey",
    "memcached",
    "elasticsearch",
    "s3",
    "gcs",
    "azure",
    "aws",
)

# Subcommands that destroy data and are never reachable through the MCP server.
DESTRUCTIVE_ARTISAN = {
    "migrate:fresh",
    "migrate:reset",
    "migrate:refresh",
    "migrate:rollback",
    "db:wipe",
    "schema:drop",
    "db:drop",
    "queue:flush",
}

RUN_COMMANDS = {
    "artisan": ["artisan"],
    "composer": ["composer"],
    "php": ["php"],
    "node": ["node"],
    "npm": ["npm"],
    "test": ["test"],
}

SAFE_NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")


def log(message):
    if os.environ.get("LASER_MCP_DEBUG"):
        print(f"laser-mcp: {message}", file=sys.stderr, flush=True)


def find_stack(explicit=None):
    candidates = []
    if explicit:
        candidates.append(Path(explicit))
    for key in ("LASERSTACK_HOME", "LASERSTACK_DIR"):
        if os.environ.get(key):
            candidates.append(Path(os.environ[key]))
    candidates.append(Path.cwd())
    candidates.append(Path.home() / "src" / "laserstack")
    for candidate in candidates:
        path = candidate.expanduser().resolve()
        if (path / "laser").is_file():
            return path
    return None


def parse_env_file(path):
    values = {}
    try:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return values
    for line in lines:
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line[len("export "):].strip()
        if "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        value = value.strip()
        if not re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", key):
            continue
        if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
            value = value[1:-1]
        values[key] = value
    return values


def parse_marker(path):
    values = {}
    try:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return values
    for line in lines:
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
            value = value[1:-1]
        if key:
            values[key] = value
    return values


def csv_values(raw):
    return [part.strip() for part in str(raw or "").split(",") if part.strip()]


def php_config_dir(version):
    version = str(version or "").strip()
    if not version:
        return None
    if version == "8.0":
        series = "8"
    else:
        series = version.replace(".", "")
    return f"config/php{series}"


class StackError(Exception):
    def __init__(self, message, code="laserstack-error", hint=None):
        super().__init__(message)
        self.code = code
        self.hint = hint


class Stack:
    def __init__(self, root):
        self.root = root
        self.env = parse_env_file(root / "env.example")
        self.env.update(parse_env_file(root / ".env"))
        self.projects_dir = (root / self.env.get("PROJECTS_DIRECTORY", "./..")).resolve()
        self.suffix = self.env.get("SUFFIX", "localdev.it")
        self.php_version = self.env.get("PHP_VERSION", "8.4")
        self.https = self.env.get("HTTPS", "on") == "on"
        self.scheme = "https" if self.https else "http"
        self.laser = root / "laser"

    def child_env(self):
        env = dict(os.environ)
        # An agent must never open a browser window on the user's desktop.
        env["LASER_UP_NO_DASHBOARD"] = "1"
        return env

    def run(self, args, cwd=None, timeout=DEFAULT_TIMEOUT):
        command = [str(self.laser), *args]
        log(f"run {' '.join(command)} (cwd={cwd or self.root})")
        try:
            proc = subprocess.run(
                command,
                cwd=str(cwd or self.root),
                capture_output=True,
                text=True,
                timeout=timeout,
                env=self.child_env(),
            )
        except FileNotFoundError:
            raise StackError(
                f"the laser script was not found at {self.laser}",
                "laser-missing",
                "run laser agents install from the Laser Stack checkout",
            )
        except subprocess.TimeoutExpired:
            raise StackError(
                f"laser {' '.join(args)} did not finish within {timeout}s",
                "command-timeout",
                "run the command by hand to watch it: laser " + " ".join(args),
            )
        return proc

    def run_json(self, args, timeout=DEFAULT_TIMEOUT):
        proc = self.run(args, timeout=timeout)
        stdout = proc.stdout.strip()
        if not stdout:
            detail = proc.stderr.strip() or f"exit code {proc.returncode}"
            raise StackError(
                f"laser {' '.join(args)} returned no JSON: {detail}",
                "invalid-output",
            )
        try:
            return json.loads(stdout)
        except json.JSONDecodeError as exc:
            detail = proc.stderr.strip()
            raise StackError(
                f"laser {' '.join(args)} did not return valid JSON: {exc}"
                + (f" ({detail})" if detail else ""),
                "invalid-output",
            )

    def projects(self):
        data = self.run_json(["list", "--json"])
        return data if isinstance(data, list) else []

    def find_project(self, name):
        if not isinstance(name, str) or not name.strip():
            raise StackError("project is required", "unknown-project")
        name = name.strip()
        if "/" in name or "\\" in name or name in (".", ".."):
            raise StackError(
                f"{name} is not a project name", "unknown-project",
                "pass the directory name under PROJECTS_DIRECTORY",
            )
        # Only a direct child of the projects directory is a project.
        folder = (self.projects_dir / name).resolve()
        if folder.parent != self.projects_dir or not folder.is_dir():
            raise StackError(
                f"no project {name} in {self.projects_dir}",
                "unknown-project",
                "call list_projects to see the projects of the stack",
            )
        return name, folder

    def url_for(self, project):
        return f"{self.scheme}://{project}.{self.suffix}/"

    def dashboard_url(self):
        return f"{self.scheme}://laserstack.{self.suffix}/"

    def known_service(self, service):
        if service in KNOWN_SERVICES:
            return True
        if re.match(r"^php[0-9][0-9]$", service):
            return (self.root / "config" / f"php{service[3:]}").is_dir()
        return False

    def validate_service_list(self, services):
        if services is None:
            return []
        if isinstance(services, str):
            services = csv_values(services)
        if not isinstance(services, list):
            raise StackError("services must be a list of names", "invalid-arguments")
        result = []
        for service in services:
            if not isinstance(service, str) or not service.strip():
                raise StackError("service names must be non-empty strings", "invalid-arguments")
            service = service.strip()
            if not self.known_service(service):
                raise StackError(
                    f"{service} is not a service of the stack",
                    "unknown-service",
                    "services: " + ", ".join(KNOWN_SERVICES),
                )
            if service not in result:
                result.append(service)
        return result

    def current_services(self, folder):
        marker = parse_marker(folder / ".laserstack")
        return csv_values(marker.get("SERVICES", ""))


# --------------------------------------------------------------------------
# Machine-readable state, built from the CLI itself

def tool_list_projects(stack, arguments):
    return {"projects": stack.projects(), "projects_dir": str(stack.projects_dir)}


def tool_stack_status(stack, arguments):
    return stack.run_json(["status", "--json"])


def tool_project_info(stack, arguments):
    project, folder = stack.find_project(arguments.get("project"))
    projects = stack.projects()
    info = next((item for item in projects if item.get("name") == project), None)
    if info is None:
        # A directory that no driver serves is still a valid project folder.
        info = {
            "name": project,
            "url": stack.url_for(project),
            "driver": "unserved",
            "marker": str(folder / ".laserstack"),
            "services": stack.current_services(folder),
        }
    marker = parse_marker(folder / ".laserstack")
    http_dir = stack.root / "config" / "nginx" / "http.d"
    result = dict(info)
    result["path"] = str(folder)
    result["marker_values"] = marker
    result["vhost"] = str(http_dir / f"{project}.conf")
    result["vhost_https"] = str(http_dir / f"{project}-https.conf")
    result["vhost_exists"] = (http_dir / f"{project}.conf").is_file()
    result["vhost_https_exists"] = (http_dir / f"{project}-https.conf").is_file()
    return result


def tool_project_logs(stack, arguments):
    service = arguments.get("service", "app")
    if not isinstance(service, str) or not SAFE_NAME.match(service):
        raise StackError("service must be a container service name", "invalid-arguments")
    lines = arguments.get("lines", 100)
    if not isinstance(lines, int) or isinstance(lines, bool) or lines < 1 or lines > 5000:
        raise StackError("lines must be an integer from 1 to 5000", "invalid-arguments")
    if arguments.get("project") is not None:
        stack.find_project(arguments.get("project"))
    proc = stack.run(["logs", "--tail", str(lines), service], timeout=60)
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout or "").strip()
        raise StackError(
            f"laser logs {service} failed: {detail}", "logs-failed",
            "check the stack state with stack_status and the service name",
        )
    return {"service": service, "lines": lines, "logs": proc.stdout}


def tool_versions(stack, arguments):
    proc = stack.run(["versions"], timeout=60)
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout or "").strip()
        raise StackError(detail or "laser versions failed", "versions-failed",
                         "start the stack with stack_up first")
    return {"versions": proc.stdout.strip()}


def tool_diagnose(stack, arguments):
    proc = stack.run(["diagnose", "--json"], timeout=60)
    stdout = proc.stdout.strip()
    if not stdout:
        raise StackError(
            "laser diagnose --json returned no output: " + proc.stderr.strip(),
            "invalid-output",
        )
    try:
        return json.loads(stdout)
    except json.JSONDecodeError as exc:
        raise StackError(f"laser diagnose --json returned invalid JSON: {exc}", "invalid-output")


def tool_get_url(stack, arguments):
    project = arguments.get("project")
    result = {"dashboard_url": stack.dashboard_url()}
    if project is not None:
        name, _folder = stack.find_project(project)
        result["project"] = name
        result["project_url"] = stack.url_for(name)
    return result


# --------------------------------------------------------------------------
# Mutating tools

def _command_result(proc):
    output = (proc.stdout or "") + (proc.stderr or "")
    if len(output) > MAX_OUTPUT:
        output = output[:MAX_OUTPUT] + "\n[output truncated]\n"
    return proc.returncode, output


def _raise_on_failure(proc, action, code):
    if proc.returncode != 0:
        _, output = _command_result(proc)
        raise StackError(f"{action} failed: {output.strip()}", code)


def tool_stack_up(stack, arguments):
    services = stack.validate_service_list(arguments.get("services"))
    args = ["up"]
    if arguments.get("rebuild"):
        args.append("--build")
    if arguments.get("recreate"):
        args.append("--force-recreate")
    args.extend(services)
    proc = stack.run(args, timeout=UP_TIMEOUT)
    code, output = _command_result(proc)
    if proc.returncode != 0:
        raise StackError(
            f"laser {' '.join(args)} failed: {output.strip()}",
            "up-failed",
            "run diagnose for the known failure codes, or laser logs <service>",
        )
    return {"exit_code": code, "output": output, "services": services}


def tool_stack_down(stack, arguments):
    proc = stack.run(["down"], timeout=180)
    code, output = _command_result(proc)
    if proc.returncode != 0:
        raise StackError(f"laser down failed: {output.strip()}", "down-failed")
    return {"exit_code": code, "output": output}


def tool_stack_restart(stack, arguments):
    services = stack.validate_service_list(arguments.get("services"))
    proc = stack.run(["restart", *services], timeout=180)
    code, output = _command_result(proc)
    if proc.returncode != 0:
        raise StackError(f"laser restart failed: {output.strip()}", "restart-failed")
    return {"exit_code": code, "output": output, "services": services}


def _use(stack, project, folder, args):
    proc = stack.run(["use", *args], cwd=folder, timeout=UP_TIMEOUT)
    code, output = _command_result(proc)
    if proc.returncode != 0:
        raise StackError(
            f"laser use {' '.join(args)} failed: {output.strip()}",
            "use-failed",
        )
    marker = parse_marker(folder / ".laserstack")
    return {
        "exit_code": code,
        "output": output,
        "project": project,
        "marker_values": marker,
        "marker": str(folder / ".laserstack"),
    }


def tool_set_project_php(stack, arguments):
    project, folder = stack.find_project(arguments.get("project"))
    version = arguments.get("version")
    if version in (None, "", "default", "off"):
        return _use(stack, project, folder, ["php", "default"])
    if not isinstance(version, str):
        raise StackError("version must be a string such as 8.4", "invalid-arguments")
    version = version.strip()
    config_dir = php_config_dir(version)
    if not config_dir or not (stack.root / config_dir).is_dir():
        available = sorted(
            p.name for p in (stack.root / "config").glob("php*")
            if p.is_dir() and re.match(r"^php[0-9]+$", p.name)
        )
        raise StackError(
            f"there is no PHP {version} in this stack",
            "unknown-php-series",
            "config dirs available: " + ", ".join(available),
        )
    return _use(stack, project, folder, ["php", version])


def tool_set_project_services(stack, arguments):
    project, folder = stack.find_project(arguments.get("project"))
    current = stack.current_services(folder)
    if "services" in arguments and arguments["services"] is not None:
        wanted = stack.validate_service_list(arguments["services"])
        add = [s for s in wanted if s not in current]
        remove = [s for s in current if s not in wanted]
    else:
        add = stack.validate_service_list(arguments.get("add"))
        remove = stack.validate_service_list(arguments.get("remove"))
        add = [s for s in add if s not in current]
        remove = [s for s in remove if s in current]
    if not add and not remove:
        return {
            "project": project,
            "services": current,
            "output": "no change",
            "marker_values": parse_marker(folder / ".laserstack"),
        }
    outputs = []
    code = 0
    if remove:
        result = _use(stack, project, folder, [",".join(remove), "off"])
        outputs.append(result["output"])
        code = result["exit_code"]
    if add:
        result = _use(stack, project, folder, [",".join(add)])
        outputs.append(result["output"])
        code = result["exit_code"]
    return {
        "exit_code": code,
        "project": project,
        "services": stack.current_services(folder),
        "output": "\n".join(part.strip() for part in outputs if part.strip()),
        "marker_values": parse_marker(folder / ".laserstack"),
    }


def tool_set_project_octane(stack, arguments):
    project, folder = stack.find_project(arguments.get("project"))
    enabled = arguments.get("enabled")
    if not isinstance(enabled, bool):
        raise StackError("enabled must be true or false", "invalid-arguments")
    args = ["octane"] if enabled else ["octane", "off"]
    return _use(stack, project, folder, args)


def tool_scan(stack, arguments):
    proc = stack.run(["scan"], timeout=120)
    code, output = _command_result(proc)
    if proc.returncode != 0:
        raise StackError(
            f"laser scan failed: {output.strip()}",
            "scan-failed",
            "the stack must be up: laser up -d",
        )
    return {"exit_code": code, "output": output}


def tool_run(stack, arguments):
    if os.environ.get("LASER_MCP_ALLOW_RUN") != "1":
        raise StackError(
            "running commands in containers is disabled on this MCP server",
            "run-disabled",
            "start the server with LASER_MCP_ALLOW_RUN=1 in the MCP command environment",
        )
    if arguments.get("confirm") is not True:
        raise StackError(
            "run needs confirm: true",
            "confirm-required",
            "call run again with confirm: true after checking the command and its arguments",
        )
    project, folder = stack.find_project(arguments.get("project"))
    command = arguments.get("command")
    if command not in RUN_COMMANDS:
        raise StackError(
            f"command must be one of: {', '.join(sorted(RUN_COMMANDS))}",
            "invalid-arguments",
        )
    args = arguments.get("args", [])
    if args is None:
        args = []
    if not isinstance(args, list) or not all(isinstance(item, str) for item in args):
        raise StackError("args must be a list of strings", "invalid-arguments")
    if any("\x00" in item for item in args):
        raise StackError("args must not contain NUL bytes", "invalid-arguments")
    if command == "artisan" and args and args[0] in DESTRUCTIVE_ARTISAN:
        raise StackError(
            f"artisan {args[0]} is on the denied list of destructive commands",
            "command-denied",
            "run it yourself if it is really needed",
        )
    proc = stack.run([*RUN_COMMANDS[command], *args], cwd=folder, timeout=RUN_TIMEOUT)
    code, output = _command_result(proc)
    result = {
        "project": project,
        "command": command,
        "args": args,
        "exit_code": code,
        "output": output,
    }
    if proc.returncode != 0:
        raise StackError(output.strip() or f"{command} exited with {code}", "run-failed")
    return result


TOOLS = [
    {
        "name": "list_projects",
        "description": "List the projects of the stack: name, URL, driver, PHP version, services, Octane state and marker path.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
        "handler": tool_list_projects,
    },
    {
        "name": "stack_status",
        "description": "Show the stack state: containers and health, active profiles, HTTPS mode, TLS source, dashboard URL.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
        "handler": tool_stack_status,
    },
    {
        "name": "project_info",
        "description": "Show one project: driver, URL, .laserstack values, vhost files and whether the stack serves it.",
        "inputSchema": {
            "type": "object",
            "properties": {"project": {"type": "string", "description": "Project directory name under PROJECTS_DIRECTORY"}},
            "required": ["project"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
        "handler": tool_project_info,
    },
    {
        "name": "project_logs",
        "description": "Tail the logs of one stack service (app, db, mariadb, postgres, redis, octane86, ...).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "project": {"type": "string", "description": "Optional project name, validated against the projects directory"},
                "service": {"type": "string", "default": "app"},
                "lines": {"type": "integer", "minimum": 1, "maximum": 5000, "default": 100},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
        "handler": tool_project_logs,
    },
    {
        "name": "versions",
        "description": "Print the tool versions baked into the running app image.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
        "handler": tool_versions,
    },
    {
        "name": "diagnose",
        "description": "Check the stack and projects for known problems and return issue codes with messages and hints.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
        "handler": tool_diagnose,
    },
    {
        "name": "get_url",
        "description": "Return the dashboard URL, and the project URL when a project is given, without opening a browser.",
        "inputSchema": {
            "type": "object",
            "properties": {"project": {"type": "string", "description": "Optional project name"}},
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
        "handler": tool_get_url,
    },
    {
        "name": "stack_up",
        "description": "Start the stack (detached, never opens the dashboard). Optionally only some services, rebuild or force recreate.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "services": {"type": "array", "items": {"type": "string"}, "description": "Optional compose services to start"},
                "rebuild": {"type": "boolean", "default": False},
                "recreate": {"type": "boolean", "default": False},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
        "handler": tool_stack_up,
    },
    {
        "name": "stack_down",
        "description": "Stop and remove the stack containers and network. Volumes stay.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": False, "destructiveHint": True, "idempotentHint": True, "openWorldHint": False},
        "handler": tool_stack_down,
    },
    {
        "name": "stack_restart",
        "description": "Restart running stack containers, optionally only the named services.",
        "inputSchema": {
            "type": "object",
            "properties": {"services": {"type": "array", "items": {"type": "string"}}},
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": False, "openWorldHint": False},
        "handler": tool_stack_restart,
    },
    {
        "name": "set_project_php",
        "description": "Set the PHP version of a project in .laserstack (or reset to the stack default). Starts the stack if it is not up.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "project": {"type": "string"},
                "version": {"type": "string", "description": "PHP series such as 8.4, or default to follow the stack"},
            },
            "required": ["project"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": True, "idempotentHint": True, "openWorldHint": False},
        "handler": tool_set_project_php,
    },
    {
        "name": "set_project_services",
        "description": "Set the services a project needs in .laserstack: exact list, or add/remove lists. Starts the stack if it is not up.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "project": {"type": "string"},
                "services": {"type": "array", "items": {"type": "string"}},
                "add": {"type": "array", "items": {"type": "string"}},
                "remove": {"type": "array", "items": {"type": "string"}},
            },
            "required": ["project"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": True, "idempotentHint": True, "openWorldHint": False},
        "handler": tool_set_project_services,
    },
    {
        "name": "set_project_octane",
        "description": "Turn Laravel Octane with FrankenPHP on or off for a project in .laserstack. Starts the stack if it is not up.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "project": {"type": "string"},
                "enabled": {"type": "boolean"},
            },
            "required": ["project", "enabled"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": True, "idempotentHint": True, "openWorldHint": False},
        "handler": tool_set_project_octane,
    },
    {
        "name": "scan",
        "description": "Regenerate the project nginx vhosts from the drivers and reload nginx when they changed.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
        "handler": tool_scan,
    },
    {
        "name": "run",
        "description": "Run artisan, composer, php, node, npm or test inside a project container. Disabled unless LASER_MCP_ALLOW_RUN=1; needs confirm: true; destructive artisan commands are denied.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "project": {"type": "string"},
                "command": {"type": "string", "enum": list(RUN_COMMANDS)},
                "args": {"type": "array", "items": {"type": "string"}},
                "confirm": {"type": "boolean", "description": "Must be true"},
            },
            "required": ["project", "command", "args", "confirm"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": True, "idempotentHint": False, "openWorldHint": False},
        "handler": tool_run,
    },
]

TOOL_INDEX = {tool["name"]: tool for tool in TOOLS}


# --------------------------------------------------------------------------
# JSON-RPC loop

def make_response(request_id, result=None, error=None):
    response = {"jsonrpc": "2.0", "id": request_id}
    if error is not None:
        response["error"] = error
    else:
        response["result"] = result
    return response


def tool_result(payload, is_error=False):
    if isinstance(payload, str):
        text = payload
        structured = None
    else:
        text = json.dumps(payload, indent=2, ensure_ascii=False)
        structured = payload if isinstance(payload, dict) else None
    result = {"content": [{"type": "text", "text": text}], "isError": is_error}
    if structured is not None:
        result["structuredContent"] = structured
    return result


def call_tool(stack, name, arguments):
    if not isinstance(arguments, dict):
        arguments = {}
    tool = TOOL_INDEX.get(name)
    if tool is None:
        return tool_result({"error": f"unknown tool {name}", "code": "unknown-tool"}, True)
    try:
        payload = tool["handler"](stack, arguments)
        return tool_result(payload)
    except StackError as exc:
        payload = {"error": str(exc), "code": exc.code}
        if exc.hint:
            payload["hint"] = exc.hint
        return tool_result(payload, True)
    except Exception as exc:  # never let one tool kill the server
        log(f"tool {name} crashed: {exc!r}")
        return tool_result({"error": str(exc), "code": "internal-error"}, True)


def handle_request(stack, message):
    method = message.get("method")
    params = message.get("params") or {}
    request_id = message.get("id")

    if method == "initialize":
        requested = params.get("protocolVersion") if isinstance(params, dict) else None
        protocol = requested if requested in SUPPORTED_PROTOCOLS else DEFAULT_PROTOCOL
        return make_response(request_id, {
            "protocolVersion": protocol,
            "capabilities": {"tools": {"listChanged": False}},
            "serverInfo": {"name": SERVER_NAME, "version": SERVER_VERSION},
            "instructions": (
                "Laser Stack local development stack. Use list_projects to see projects, "
                "stack_status and diagnose to check the stack, project_logs for container logs. "
                "Prefer read tools; stack_up/stack_down/set_project_* change the local stack. "
                "run is disabled unless the server starts with LASER_MCP_ALLOW_RUN=1 and needs confirm: true. "
                "The server never opens a browser on the user's machine."
            ),
        })

    if method == "ping":
        return make_response(request_id, {})

    if method == "tools/list":
        public = []
        for tool in TOOLS:
            public.append({
                "name": tool["name"],
                "description": tool["description"],
                "inputSchema": tool["inputSchema"],
                "annotations": tool["annotations"],
            })
        return make_response(request_id, {"tools": public})

    if method == "tools/call":
        if not isinstance(params, dict):
            return make_response(request_id, error={"code": -32602, "message": "invalid params"})
        name = params.get("name")
        arguments = params.get("arguments", {})
        return make_response(request_id, call_tool(stack, name, arguments))

    if isinstance(method, str) and method.startswith("notifications/"):
        return None

    return make_response(request_id, error={"code": -32601, "message": f"method not found: {method}"})


def serve(stack):
    stdin = sys.stdin.buffer
    for raw in stdin:
        raw = raw.strip()
        if not raw:
            continue
        try:
            message = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            response = make_response(None, error={"code": -32700, "message": f"parse error: {exc}"})
            sys.stdout.write(json.dumps(response) + "\n")
            sys.stdout.flush()
            continue
        if not isinstance(message, dict) or "method" not in message:
            if isinstance(message, dict) and "id" in message:
                response = make_response(message.get("id"), error={"code": -32600, "message": "invalid request"})
                sys.stdout.write(json.dumps(response) + "\n")
                sys.stdout.flush()
            continue
        # A message without an id is a notification and gets no response.
        is_notification = "id" not in message
        try:
            response = handle_request(stack, message)
        except Exception as exc:
            log(f"request crashed: {exc!r}")
            if is_notification:
                continue
            response = make_response(message.get("id"), error={"code": -32603, "message": str(exc)})
        if response is None or is_notification:
            continue
        sys.stdout.write(json.dumps(response, ensure_ascii=False) + "\n")
        sys.stdout.flush()


def main(argv=None):
    parser = argparse.ArgumentParser(description="Laser Stack MCP server (stdio)")
    parser.add_argument("--stack", help="path to the Laser Stack checkout")
    args = parser.parse_args(argv)
    root = find_stack(args.stack)
    if root is None:
        print(
            "laser-mcp: no Laser Stack checkout found; set LASERSTACK_HOME or pass --stack",
            file=sys.stderr,
        )
        return 1
    log(f"stack root {root}")
    stack = Stack(root)
    try:
        serve(stack)
    except KeyboardInterrupt:
        return 0
    except BrokenPipeError:
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
