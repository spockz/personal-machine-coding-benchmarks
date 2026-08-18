#!/usr/bin/env bash
set -euo pipefail

SUITE_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
RESULTS_ROOT="$SUITE_ROOT/results"
README="$SUITE_ROOT/README.md"
START_MARK='<!-- benchmark-report:start -->'
END_MARK='<!-- benchmark-report:end -->'

command -v jq >/dev/null 2>&1 || { echo "error: jq is required to generate the report" >&2; exit 1; }

work_dir=$(mktemp -d "${TMPDIR:-/tmp}/benchmark-report.XXXXXX")
trap 'rm -rf "$work_dir"' EXIT
records="$work_dir/records.tsv"
best="$work_dir/best.tsv"
generated="$work_dir/generated.md"
: > "$records"

clean_label() {
  printf '%s' "$1" | sed -E 's/["`\[\]]//g; s/[[:space:]]+/ /g'
}

if [[ -d $RESULTS_ROOT ]]; then
  while IFS= read -r result_file; do
    run_dir=$(dirname "$result_file")
    metadata="$run_dir/metadata.json"
    [[ -f $metadata ]] || continue
    jq -e '.results | type == "array"' "$result_file" >/dev/null 2>&1 || continue
    jq -e '.outcome == "succeeded"' "$metadata" >/dev/null 2>&1 || continue
    machine_key=$(jq -r '.machine_key // empty' "$metadata")
    machine_label=$(jq -r '.machine.display_label // ([.machine.cpu_model, ((.machine.physical_cores // "unknown") + " cores"), (if (.machine.memory_bytes | test("^[0-9]+$")) then ((.machine.memory_bytes | tonumber) / 1073741824 | tostring) + " GiB" else "unknown memory" end)] | join(" · "))' "$metadata")
    cpu_model=$(jq -r '.machine.cpu_model // "unknown"' "$metadata")
    physical_cores=$(jq -r '.machine.physical_cores // "unknown"' "$metadata")
    logical_cores=$(jq -r '.machine.logical_cores // "unknown"' "$metadata")
    memory_bytes=$(jq -r '.machine.memory_bytes // "unknown"' "$metadata")
    memory_speed=$(jq -r '.machine.memory_speed // "unknown"' "$metadata")
    os=$(jq -r '.machine.os // "unknown"' "$metadata")
    os_version=$(jq -r '.machine.os_version // "unknown"' "$metadata")
    architecture=$(jq -r '.machine.architecture // "unknown"' "$metadata")
    run_counter=$(jq -r '.run_counter' "$metadata")
    project=$(basename "$result_file" .json)
    [[ -n $machine_key ]] || continue
    jq -r --arg machine_key "$machine_key" --arg machine_label "$machine_label" --arg cpu_model "$cpu_model" \
      --arg physical_cores "$physical_cores" --arg logical_cores "$logical_cores" --arg memory_bytes "$memory_bytes" \
      --arg memory_speed "$memory_speed" --arg os "$os" --arg os_version "$os_version" --arg architecture "$architecture" \
      --arg project "$project" --arg run "$run_counter" \
      '.results[] | select((.mean | type) == "number") |
       [$machine_key, $machine_label, $cpu_model, $physical_cores, $logical_cores, $memory_bytes,
        $memory_speed, $os, $os_version, $architecture, ($project + "/" + .command), .mean, (.stddev // 0), $run] | @tsv' \
      "$result_file" >> "$records"
  done < <(find "$RESULTS_ROOT" -mindepth 3 -maxdepth 3 -name '*.json' ! -name metadata.json -type f | LC_ALL=C sort)
fi

LC_ALL=C sort -t $'\t' -k1,1 -k11,11 -k12,12g "$records" | awk -F '\t' '!seen[$1 FS $11]++' > "$best"

{
  echo "$START_MARK"
  echo '## Benchmark results'
  echo
  echo '_Generated from raw hyperfine JSON by `./benchmark.sh report`. Lower is better; timings are seconds._'
  echo
  if [[ ! -s $best ]]; then
    echo 'No benchmark results are available yet. Run `./benchmark.sh` to populate this section.'
  else
    while IFS= read -r benchmark; do
      [[ -n $benchmark ]] || continue
      labels=(); values=(); maximum=0
      while IFS=$'\t' read -r machine_key machine_label cpu physical logical memory speed os os_version arch key mean stddev run; do
        [[ $key == "$benchmark" ]] || continue
        labels+=("$(clean_label "$machine_label")")
        values+=("$(printf '%.6f' "$mean")")
        maximum=$(awk -v a="$maximum" -v b="$mean" 'BEGIN {print (a>b?a:b)}')
      done < "$best"
      upper=$(awk -v value="$maximum" 'BEGIN {v=value*1.10; if (v<=0) v=1; printf "%.6f", v}')
      label_csv=$(printf '"%s", ' "${labels[@]}"); label_csv=${label_csv%, }
      value_csv=$(IFS=', '; echo "${values[*]}")
      echo "### Command: \`$benchmark\`"
      echo
      echo '```mermaid'
      echo 'xychart-beta'
      echo "    title \"$(clean_label "$benchmark") by machine\""
      echo "    x-axis [$label_csv]"
      echo "    y-axis \"Seconds\" 0 --> $upper"
      echo "    bar [$value_csv]"
      echo '```'
      echo
    done < <(cut -f11 "$best" | LC_ALL=C sort -u)

    while IFS= read -r machine_key; do
      [[ -n $machine_key ]] || continue
      labels=(); values=(); maximum=0; display_machine=
      while IFS=$'\t' read -r key current_machine cpu physical logical memory speed os os_version arch benchmark mean stddev run; do
        [[ $key == "$machine_key" ]] || continue
        display_machine=$current_machine
        labels+=("$(clean_label "$benchmark")")
        values+=("$(printf '%.6f' "$mean")")
        maximum=$(awk -v a="$maximum" -v b="$mean" 'BEGIN {print (a>b?a:b)}')
      done < "$best"
      upper=$(awk -v value="$maximum" 'BEGIN {v=value*1.10; if (v<=0) v=1; printf "%.6f", v}')
      label_csv=$(printf '"%s", ' "${labels[@]}"); label_csv=${label_csv%, }
      value_csv=$(IFS=', '; echo "${values[*]}")
      echo "### Machine: $(clean_label "$display_machine")"
      echo
      echo '```mermaid'
      echo 'xychart-beta'
      echo "    title \"Best commands on $(clean_label "$display_machine")\""
      echo "    x-axis [$label_csv]"
      echo "    y-axis \"Seconds\" 0 --> $upper"
      echo "    bar [$value_csv]"
      echo '```'
      echo
    done < <(cut -f1 "$best" | LC_ALL=C sort -u)

    echo '### Selected measurements'
    echo
    echo '| Label | Processor | Physical cores | Logical cores | Memory | Memory speed | OS | Architecture | Benchmark | Run | Mean (s) | Std. dev. (s) |'
    echo '|---|---|---:|---:|---:|---|---|---|---|---:|---:|---:|'
    while IFS=$'\t' read -r machine_key machine_label cpu physical logical memory speed os os_version arch benchmark mean stddev run; do
      memory_display=$(awk -v bytes="$memory" 'BEGIN {if (bytes ~ /^[0-9]+$/) {gib=bytes/1073741824; if (gib==int(gib)) printf "%d GiB", gib; else printf "%.1f GiB", gib} else print "unknown"}')
      printf '| %s | %s | %s | %s | %s | %s | %s %s | %s | `%s` | %s | %.6f | %.6f |\n' \
        "$(clean_label "$machine_label")" "$(clean_label "$cpu")" "$physical" "$logical" "$memory_display" \
        "$(clean_label "$speed")" "$(clean_label "$os")" "$(clean_label "$os_version")" "$(clean_label "$arch")" "$benchmark" "$run" "$mean" "$stddev"
    done < "$best"
  fi
  echo "$END_MARK"
} > "$generated"

if [[ ! -f $README ]]; then
  printf '# Benchmark suite\n\n%s\n%s\n' "$START_MARK" "$END_MARK" > "$README"
fi

awk -v start="$START_MARK" -v end="$END_MARK" -v generated="$generated" '
  $0 == start {
    while ((getline line < generated) > 0) print line
    close(generated)
    replacing=1
    next
  }
  $0 == end { replacing=0; next }
  !replacing { print }
' "$README" > "$work_dir/README.md"

if ! grep -Fq "$START_MARK" "$README"; then
  printf '\n' >> "$work_dir/README.md"
  cat "$generated" >> "$work_dir/README.md"
fi
mv "$work_dir/README.md" "$README"
echo "Updated $README"
