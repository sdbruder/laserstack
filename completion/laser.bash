# bash completion for Laser Stack's laser CLI
#
# Install for the current shell:
#   source <(laser completion bash)
# Or save it in the bash-completion directory:
#   laser completion bash > ~/.local/share/bash-completion/completions/laser
#   (on macOS with Homebrew: $(brew --prefix)/etc/bash_completion.d/laser)

_laser_complete() {
  local cur prev cmd i prefix value
  COMPREPLY=()
  cur="${COMP_WORDS[COMP_CWORD]}"
  prev="${COMP_WORDS[COMP_CWORD-1]:-}"
  cmd="${COMP_WORDS[1]:-}"

  local commands="agent-rules agents artisan completion composer dashboard diagnose dockerhelp down help list mcp mysql new npm npx open php psql scan share shell stats status test tinker trust tls update up use versions yarn"
  local compose_commands="build config cp create events exec images kill logs pause port ps pull push restart rm run scale start stop top unpause wait watch"
  local compose_services="app db mariadb postgres redis valkey memcached elasticsearch s3 s3-permissions gcs azure aws php74 php80 php81 php82 php83 php84 php85 php86 octane82 octane83 octane84 octane85 octane86"
  local engines="php octane mysql mariadb postgres redis valkey memcached elasticsearch s3 gcs azure aws"
  local php_versions="7.4 8.0 8.1 8.2 8.3 8.4 8.5 8.6 default off"
  local agent_names="claude cursor codex copilot agents"

  if [ "$COMP_CWORD" -eq 1 ]; then
    # shellcheck disable=SC2207
    COMPREPLY=( $(compgen -W "$commands $compose_commands" -- "$cur") )
    return 0
  fi

  case "$cmd" in
  list | status | diagnose)
    COMPREPLY=( $(compgen -W "--json" -- "$cur") )
    ;;
  update)
    COMPREPLY=( $(compgen -W "--check" -- "$cur") )
    ;;
  tls)
    COMPREPLY=( $(compgen -W "--global --local" -- "$cur") )
    ;;
  trust)
    COMPREPLY=( $(compgen -W "--remove" -- "$cur") )
    ;;
  scan)
    COMPREPLY=( $(compgen -W "--fromscratch" -- "$cur") )
    ;;
  completion)
    COMPREPLY=( $(compgen -W "bash zsh" -- "$cur") )
    ;;
  mcp)
    if [ "$prev" == "--stack" ]; then
      COMPREPLY=( $(compgen -d -- "$cur") )
      return 0
    fi
    if [[ "$cur" == --stack=* ]]; then
      prefix="--stack="
      value="${cur#--stack=}"
      COMPREPLY=( $(compgen -d -- "$value") )
      for i in "${!COMPREPLY[@]}"; do
        COMPREPLY[$i]="${prefix}${COMPREPLY[$i]}"
      done
    else
      COMPREPLY=( $(compgen -W "--stack --help" -- "$cur") )
    fi
    ;;
  agents)
    if [ "$COMP_CWORD" -eq 2 ]; then
      COMPREPLY=( $(compgen -W "install help --help -h" -- "$cur") )
    elif [ "${COMP_WORDS[2]:-}" == "install" ]; then
      if [ "$prev" == "--agent" ]; then
        COMPREPLY=( $(compgen -W "$agent_names" -- "$cur") )
        return 0
      fi
      if [[ "$cur" == --agent=* ]]; then
        prefix="--agent="
        value="${cur#--agent=}"
        COMPREPLY=( $(compgen -W "$agent_names" -- "$value") )
        for i in "${!COMPREPLY[@]}"; do
          COMPREPLY[$i]="${prefix}${COMPREPLY[$i]}"
        done
      else
        COMPREPLY=( $(compgen -W "--agent --no-mcp --global --help -h" -- "$cur") )
      fi
    fi
    ;;
  use)
    if [ "$COMP_CWORD" -eq 2 ]; then
      COMPREPLY=( $(compgen -W "$engines" -- "$cur") )
    elif [ "${COMP_WORDS[2]:-}" == "php" ]; then
      COMPREPLY=( $(compgen -W "$php_versions" -- "$cur") )
    elif [ "${COMP_WORDS[2]:-}" == "octane" ]; then
      COMPREPLY=( $(compgen -W "on off frankenphp remove" -- "$cur") )
    else
      COMPREPLY=( $(compgen -W "on off" -- "$cur") )
    fi
    ;;
  up | down | logs | ps | stop | start | restart | top | pull | build | create | rm | exec)
    _laser_compose_complete "$cmd" "$cur" "$prev"
    ;;
  esac

  return 0
}

_laser_compose_complete() {
  local cmd=$1 cur=$2 prev=$3
  local services="app db mariadb postgres redis valkey memcached elasticsearch s3 s3-permissions gcs azure aws php74 php80 php81 php82 php83 php84 php85 php86 octane82 octane83 octane84 octane85 octane86"

  if [ "$prev" == "--profile" ]; then
    COMPREPLY=( $(compgen -W "$services mysql" -- "$cur") )
    return 0
  fi

  case "$cmd" in
  logs)
    case "$prev" in
    --tail | --since | --until) return 0 ;;
    esac
    if [[ "$cur" == -* ]]; then
      COMPREPLY=( $(compgen -W "-f --follow --tail --timestamps --since --until --no-color" -- "$cur") )
    else
      COMPREPLY=( $(compgen -W "$services" -- "$cur") )
    fi
    ;;
  ps)
    if [[ "$cur" == -* ]]; then
      COMPREPLY=( $(compgen -W "-a -q --all --quiet --format --services --status" -- "$cur") )
    else
      COMPREPLY=( $(compgen -W "$services" -- "$cur") )
    fi
    ;;
  up)
    if [[ "$cur" == -* ]]; then
      COMPREPLY=( $(compgen -W "-d --detach --build --force-recreate --no-recreate --remove-orphans --no-deps --profile" -- "$cur") )
    else
      COMPREPLY=( $(compgen -W "$services" -- "$cur") )
    fi
    ;;
  down)
    COMPREPLY=( $(compgen -W "--remove-orphans --timeout" -- "$cur") )
    ;;
  exec)
    if [[ "$cur" == -* ]]; then
      COMPREPLY=( $(compgen -W "-T -e --env --workdir -u --user" -- "$cur") )
    else
      COMPREPLY=( $(compgen -W "$services" -- "$cur") )
    fi
    ;;
  *)
    if [[ "$cur" == -* ]]; then
      COMPREPLY=( $(compgen -W "--help" -- "$cur") )
    else
      COMPREPLY=( $(compgen -W "$services" -- "$cur") )
    fi
    ;;
  esac
}

complete -F _laser_complete laser
