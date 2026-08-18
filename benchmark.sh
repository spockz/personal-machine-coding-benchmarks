#!/usr/bin/env bash
set -euo pipefail

SUITE_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECTS_ROOT="$SUITE_ROOT/projects"
RESULTS_ROOT="$SUITE_ROOT/results"
DEFAULT_WARMUP=1
DEFAULT_RUNS=10

usage() {
  cat <<'EOF'
Usage:
  ./benchmark.sh [run] [--project NAME ...] [--warmup N] [--runs N]
                 [--machine-label LABEL] [--memory-speed SPEED]
  ./benchmark.sh report
  ./benchmark.sh list

With no arguments, every project containing benchmark.conf is benchmarked.
Command-line timing options override project settings and suite defaults.
If memory speed cannot be detected, interactive runs prompt for an optional
free-form value. Automatic values use MT/s or MHz.
EOF
}

install_hint() {
  local dependency=$1
  case "$(uname -s)" in
    Darwin) echo "Install it with: brew install $dependency" ;;
    Linux)
      if command -v apt-get >/dev/null 2>&1; then
        echo "Install it with: sudo apt-get update && sudo apt-get install $dependency"
      elif command -v dnf >/dev/null 2>&1; then
        echo "Install it with: sudo dnf install $dependency"
      elif command -v pacman >/dev/null 2>&1; then
        echo "Install it with: sudo pacman -S $dependency"
      else
        echo "Install '$dependency' with your system package manager."
      fi
      ;;
    *) echo "Install '$dependency' with your system package manager." ;;
  esac
}

require_command() {
  local command_name=$1
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "error: required command '$command_name' was not found" >&2
    install_hint "$command_name" >&2
    exit 1
  fi
}

positive_integer() {
  [[ $1 =~ ^[0-9]+$ ]] && (( 10#$1 > 0 ))
}

discover_projects() {
  local manifest
  {
    while IFS= read -r manifest; do
      basename "$(dirname "$manifest")"
    done < <(find "$PROJECTS_ROOT" -mindepth 2 -maxdepth 2 -name benchmark.conf -type f)
    while IFS= read -r manifest; do
      basename "$manifest" .benchmark.conf
    done < <(find "$PROJECTS_ROOT" -mindepth 1 -maxdepth 1 -name '*.benchmark.conf' -type f)
  } | LC_ALL=C sort -u
}

project_manifest() {
  local project=$1
  if [[ -f $PROJECTS_ROOT/$project/benchmark.conf ]]; then
    printf '%s\n' "$PROJECTS_ROOT/$project/benchmark.conf"
  elif [[ -f $PROJECTS_ROOT/$project.benchmark.conf ]]; then
    printf '%s\n' "$PROJECTS_ROOT/$project.benchmark.conf"
  else
    return 1
  fi
}

sanitize_key_part() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//' | cut -c1-80
}

human_memory() {
  awk -v bytes="$1" 'BEGIN {
    if (bytes !~ /^[0-9]+$/) { print "unknown memory"; exit }
    gib = bytes / 1073741824
    if (gib == int(gib)) printf "%d GiB\n", gib
    else printf "%.1f GiB\n", gib
  }'
}

default_machine_label() {
  local core_label memory_label
  if [[ $PHYSICAL_CORES == "$LOGICAL_CORES" ]]; then
    core_label="$PHYSICAL_CORES cores"
  else
    core_label="$PHYSICAL_CORES physical/$LOGICAL_CORES logical cores"
  fi
  memory_label=$(human_memory "$MEMORY_BYTES")
  printf '%s · %s · %s' "$CPU_MODEL" "$core_label" "$memory_label"
}

machine_metadata() {
  local system arch machine_model cpu_model physical_cores logical_cores memory_bytes os_name os_version hardware_info memory_value memory_unit detected_memory_speed
  system=$(uname -s)
  arch=$(uname -m)

  case "$system" in
    Darwin)
      machine_model=$(sysctl -n hw.model 2>/dev/null || true)
      cpu_model=$(sysctl -n machdep.cpu.brand_string 2>/dev/null || true)
      physical_cores=$(sysctl -n hw.physicalcpu 2>/dev/null || true)
      logical_cores=$(sysctl -n hw.logicalcpu 2>/dev/null || true)
      memory_bytes=$(sysctl -n hw.memsize 2>/dev/null || true)

      # sysctl can be restricted in containers and managed shells. Keep a
      # system_profiler fallback so all fields in the result key stay useful.
      if [[ -z $machine_model || -z $cpu_model || -z $physical_cores || -z $logical_cores || -z $memory_bytes ]]; then
        hardware_info=$(system_profiler SPHardwareDataType 2>/dev/null || true)
        [[ -n $machine_model ]] || machine_model=$(printf '%s\n' "$hardware_info" | awk -F: '/Model Identifier:/ {sub(/^[ \t]+/, "", $2); print $2; exit}')
        [[ -n $cpu_model ]] || cpu_model=$(printf '%s\n' "$hardware_info" | awk -F: '/Chip:/ {sub(/^[ \t]+/, "", $2); print $2; exit}')
        [[ -n $physical_cores ]] || physical_cores=$(printf '%s\n' "$hardware_info" | awk -F: '/Total Number of Cores:/ {sub(/^[ \t]+/, "", $2); split($2, value, " "); print value[1]; exit}')
        [[ -n $logical_cores ]] || logical_cores=$(getconf _NPROCESSORS_ONLN 2>/dev/null || true)
        if [[ -z $memory_bytes ]]; then
          read -r memory_value memory_unit < <(printf '%s\n' "$hardware_info" | awk -F: '/Memory:/ {sub(/^[ \t]+/, "", $2); print $2; exit}')
          case ${memory_unit:-} in
            GB) memory_bytes=$(awk -v value="$memory_value" 'BEGIN {printf "%.0f", value * 1024 * 1024 * 1024}') ;;
            TB) memory_bytes=$(awk -v value="$memory_value" 'BEGIN {printf "%.0f", value * 1024 * 1024 * 1024 * 1024}') ;;
            MB) memory_bytes=$(awk -v value="$memory_value" 'BEGIN {printf "%.0f", value * 1024 * 1024}') ;;
          esac
        fi
      fi
      [[ -n $machine_model ]] || machine_model=unknown-machine
      [[ -n $cpu_model ]] || cpu_model=unknown-cpu
      [[ -n $physical_cores ]] || physical_cores=unknown
      [[ -n $logical_cores ]] || logical_cores=unknown
      [[ -n $memory_bytes ]] || memory_bytes=unknown
      os_name=macos
      os_version=$(sw_vers -productVersion 2>/dev/null || uname -r)
      detected_memory_speed=$(system_profiler SPMemoryDataType 2>/dev/null | awk -F: '/Speed:/ {sub(/^[ \t]+/, "", $2); print $2; exit}' || true)
      ;;
    Linux)
      machine_model=$(cat /sys/devices/virtual/dmi/id/product_name 2>/dev/null || echo unknown-machine)
      cpu_model=$(awk -F: '/model name/ { sub(/^[ \t]+/, "", $2); print $2; exit }' /proc/cpuinfo 2>/dev/null || true)
      [[ -n $cpu_model ]] || cpu_model=unknown-cpu
      logical_cores=$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || echo unknown)
      physical_cores=$(awk '/physical id/ {p=$4} /core id/ {c=$4; seen[p ":" c]=1} END {if (length(seen)) print length(seen)}' /proc/cpuinfo 2>/dev/null || true)
      [[ -n $physical_cores ]] || physical_cores=$(lscpu -p=CORE,SOCKET 2>/dev/null | awk -F, '!/^#/ {seen[$1 ":" $2]=1} END {if (length(seen)) print length(seen)}')
      [[ -n $physical_cores ]] || physical_cores=unknown
      memory_bytes=$(awk '/MemTotal:/ {print $2 * 1024; exit}' /proc/meminfo 2>/dev/null || true)
      [[ -n $memory_bytes ]] || memory_bytes=unknown
      if [[ -r /etc/os-release ]]; then
        os_name=$(awk -F= '$1=="ID" {gsub(/^"|"$/, "", $2); print $2}' /etc/os-release)
        os_version=$(awk -F= '$1=="VERSION_ID" {gsub(/^"|"$/, "", $2); print $2}' /etc/os-release)
      fi
      [[ -n ${os_name:-} ]] || os_name=linux
      [[ -n ${os_version:-} ]] || os_version=$(uname -r)
      detected_memory_speed=$(dmidecode --type memory 2>/dev/null | awk -F: '
        /^[ \t]+Configured Memory Speed:/ {sub(/^[ \t]+/, "", $2); if ($2 !~ /Unknown|0 MT\/s/ && !configured) configured=$2}
        /^[ \t]+Speed:/ {sub(/^[ \t]+/, "", $2); if ($2 !~ /Unknown|0 MT\/s/ && !rated) rated=$2}
        END {if (configured) print configured; else if (rated) print rated}' || true)
      if [[ -z $detected_memory_speed ]] && command -v decode-dimms >/dev/null 2>&1; then
        detected_memory_speed=$(decode-dimms 2>/dev/null | awk '/^Speed[ \t]+/ {for (i=2; i<=NF; i++) printf "%s%s", $i, (i<NF ? " " : "\n"); exit}' || true)
      fi
      ;;
    *)
      echo "error: unsupported operating system: $system" >&2
      exit 1
      ;;
  esac

  MACHINE_MODEL=$machine_model
  CPU_MODEL=$cpu_model
  PHYSICAL_CORES=$physical_cores
  LOGICAL_CORES=$logical_cores
  MEMORY_BYTES=$memory_bytes
  OS_NAME=$os_name
  OS_VERSION=$os_version
  ARCH=$arch
  DETECTED_MEMORY_SPEED=$detected_memory_speed
  MACHINE_KEY="$(sanitize_key_part "$machine_model")__$(sanitize_key_part "$cpu_model")__$(sanitize_key_part "${physical_cores}p-${logical_cores}l")__$(sanitize_key_part "${memory_bytes}b")__$(sanitize_key_part "${os_name}-${os_version}-${arch}")"
}

allocate_run_directory() {
  local machine_dir counter candidate
  machine_dir="$RESULTS_ROOT/$MACHINE_KEY"
  mkdir -p "$machine_dir"
  counter=1
  while :; do
    candidate=$(printf '%s/run-%04d' "$machine_dir" "$counter")
    if mkdir "$candidate" 2>/dev/null; then
      RUN_COUNTER=$counter
      RUN_DIRECTORY=$candidate
      return
    fi
    ((counter += 1))
  done
}

write_metadata() {
  local outcome=$1
  shift
  jq -n \
    --arg machine_key "$MACHINE_KEY" \
    --arg machine_model "$MACHINE_MODEL" \
    --arg cpu_model "$CPU_MODEL" \
    --arg physical_cores "$PHYSICAL_CORES" \
    --arg logical_cores "$LOGICAL_CORES" \
    --arg memory_bytes "$MEMORY_BYTES" \
    --arg memory_speed "$MEMORY_SPEED" \
    --arg display_label "$MACHINE_LABEL" \
    --arg os_name "$OS_NAME" \
    --arg os_version "$OS_VERSION" \
    --arg architecture "$ARCH" \
    --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg outcome "$outcome" \
    --argjson run_counter "$RUN_COUNTER" \
    --argjson projects "$(printf '%s\n' "$@" | jq -R . | jq -s .)" \
    '{schema_version: 1, machine_key: $machine_key, run_counter: $run_counter,
      timestamp_utc: $timestamp, outcome: $outcome, projects: $projects,
      machine: {model: $machine_model, cpu_model: $cpu_model,
        physical_cores: $physical_cores, logical_cores: $logical_cores,
        memory_bytes: $memory_bytes, memory_speed: $memory_speed,
        display_label: $display_label, os: $os_name, os_version: $os_version,
        architecture: $architecture}}' > "$RUN_DIRECTORY/metadata.json"
}

run_project() {
  local project=$1 cli_warmup=$2 cli_runs=$3 project_dir manifest warmup runs output command_output merged_output
  project_dir="$PROJECTS_ROOT/$project"
  manifest=$(project_manifest "$project") || { echo "error: unknown project '$project'" >&2; return 1; }

  unset BENCHMARK_NAMES BENCHMARK_COMMANDS BENCHMARK_PREPARE BENCHMARK_WARMUP BENCHMARK_RUNS BENCHMARK_SETUP_COMMAND
  # shellcheck source=/dev/null
  source "$manifest"
  if declare -p BENCHMARK_SETUP_COMMAND >/dev/null 2>&1; then
    declare -p BENCHMARK_SETUP_COMMAND 2>/dev/null | grep -q '^declare -a' || {
      echo "error: BENCHMARK_SETUP_COMMAND in $manifest must be an indexed array" >&2
      return 1
    }
    (( ${#BENCHMARK_SETUP_COMMAND[@]} > 0 )) || {
      echo "error: BENCHMARK_SETUP_COMMAND in $manifest is empty" >&2
      return 1
    }
    "${BENCHMARK_SETUP_COMMAND[@]}" || return 1
  fi
  [[ -d $project_dir ]] || { echo "error: project directory is missing: $project_dir" >&2; return 1; }
  declare -p BENCHMARK_NAMES >/dev/null 2>&1 || { echo "error: $manifest does not define BENCHMARK_NAMES" >&2; return 1; }
  declare -p BENCHMARK_COMMANDS >/dev/null 2>&1 || { echo "error: $manifest does not define BENCHMARK_COMMANDS" >&2; return 1; }
  (( ${#BENCHMARK_NAMES[@]} > 0 )) || { echo "error: $project has no benchmark commands" >&2; return 1; }
  (( ${#BENCHMARK_NAMES[@]} == ${#BENCHMARK_COMMANDS[@]} )) || { echo "error: $project has different name and command counts" >&2; return 1; }

  warmup=${cli_warmup:-${BENCHMARK_WARMUP:-$DEFAULT_WARMUP}}
  runs=${cli_runs:-${BENCHMARK_RUNS:-$DEFAULT_RUNS}}
  positive_integer "$warmup" || { echo "error: warmup must be a positive integer" >&2; return 1; }
  positive_integer "$runs" || { echo "error: runs must be a positive integer" >&2; return 1; }

  jq -n '{results: []}' > "$RUN_DIRECTORY/$project.json"
  output="$RUN_DIRECTORY/$project.json"

  local index
  for index in "${!BENCHMARK_NAMES[@]}"; do
    local args=(--warmup "$warmup" --runs "$runs" --style basic)
    [[ -z ${BENCHMARK_PREPARE:-} ]] || args+=(--prepare "$BENCHMARK_PREPARE")
    args+=(--command-name "${BENCHMARK_NAMES[$index]}" "${BENCHMARK_COMMANDS[$index]}")
    command_output="$RUN_DIRECTORY/.${project}-${index}.json"
    merged_output="$RUN_DIRECTORY/.${project}-${index}-merged.json"
    args+=(--export-json "$command_output")

    echo "Benchmarking $project: ${BENCHMARK_NAMES[$index]}"
    if (cd "$project_dir" && hyperfine "${args[@]}"); then
      jq -s '{results: (.[0].results + .[1].results)}' "$output" "$command_output" > "$merged_output"
      mv "$merged_output" "$output"
    else
      echo "warning: benchmark failed and will be omitted: $project/${BENCHMARK_NAMES[$index]}" >&2
    fi
    rm -f "$command_output" "$merged_output"
  done
}

command=${1:-run}
if [[ $command == report ]]; then
  require_command jq
  exec "$SUITE_ROOT/scripts/report.sh"
elif [[ $command == list ]]; then
  discover_projects
  exit 0
elif [[ $command == -h || $command == --help ]]; then
  usage
  exit 0
elif [[ $command == run ]]; then
  [[ $# -eq 0 ]] || shift
elif [[ $command == --* ]]; then
  command=run
else
  echo "error: unknown command '$command'" >&2
  usage >&2
  exit 2
fi

require_command hyperfine
require_command jq

selected_projects=()
cli_warmup=
cli_runs=
machine_label_override=
memory_speed_override=
while (( $# )); do
  case "$1" in
    --project)
      [[ $# -ge 2 ]] || { echo "error: --project requires a name" >&2; exit 2; }
      selected_projects+=("$2"); shift 2 ;;
    --warmup)
      [[ $# -ge 2 ]] || { echo "error: --warmup requires a number" >&2; exit 2; }
      cli_warmup=$2; shift 2 ;;
    --runs)
      [[ $# -ge 2 ]] || { echo "error: --runs requires a number" >&2; exit 2; }
      cli_runs=$2; shift 2 ;;
    --machine-label)
      [[ $# -ge 2 ]] || { echo "error: --machine-label requires a value" >&2; exit 2; }
      machine_label_override=$2; shift 2 ;;
    --memory-speed)
      [[ $# -ge 2 ]] || { echo "error: --memory-speed requires a value" >&2; exit 2; }
      memory_speed_override=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "error: unknown option '$1'" >&2; usage >&2; exit 2 ;;
  esac
done

if (( ${#selected_projects[@]} == 0 )); then
  mapfile_supported=false
  if [[ ${BASH_VERSINFO[0]} -ge 4 ]]; then mapfile_supported=true; fi
  if $mapfile_supported; then
    mapfile -t selected_projects < <(discover_projects)
  else
    while IFS= read -r project; do selected_projects+=("$project"); done < <(discover_projects)
  fi
fi
(( ${#selected_projects[@]} > 0 )) || { echo "error: no benchmark projects found" >&2; exit 1; }

machine_metadata
MEMORY_SPEED=${memory_speed_override:-$DETECTED_MEMORY_SPEED}
if [[ -z $MEMORY_SPEED && -t 0 && -t 1 ]]; then
  read -r -p "Memory speed was not detected. Enter it (for example 6400 MT/s), or press Enter for unknown: " MEMORY_SPEED
fi
[[ -n $MEMORY_SPEED ]] || MEMORY_SPEED=unknown
MACHINE_LABEL=${machine_label_override:-$(default_machine_label)}
allocate_run_directory
write_metadata running "${selected_projects[@]}"
echo "Results: $RUN_DIRECTORY"

for project in "${selected_projects[@]}"; do
  if ! run_project "$project" "$cli_warmup" "$cli_runs"; then
    write_metadata failed "${selected_projects[@]}"
    exit 1
  fi
done

write_metadata succeeded "${selected_projects[@]}"
"$SUITE_ROOT/scripts/report.sh"
