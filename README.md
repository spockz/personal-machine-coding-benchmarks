# Hyperfine multi-project benchmark suite

This repository benchmarks commands from multiple projects with
[hyperfine](https://github.com/sharkdp/hyperfine). Projects live under
`projects/` and declare their commands in either an in-project
`benchmark.conf` or an adjacent `projects/<name>.benchmark.conf` when project
sources are downloaded during first-time setup.

## Prerequisites

Install `hyperfine` and `jq` with the package manager for your operating system:

```sh
# macOS
brew install hyperfine jq

# Debian / Ubuntu
sudo apt-get update
sudo apt-get install hyperfine jq

# RHEL / CentOS / Fedora
sudo dnf install hyperfine jq

# Arch Linux
sudo pacman -S hyperfine jq
```

No Python, pyenv, Node.js, or local Mermaid installation is required. Mermaid
diagrams in this README are rendered by compatible Markdown viewers such as
GitHub.

The Envoy benchmark additionally requires Bazel. Envoy recommends installing
[Bazelisk](https://github.com/bazelbuild/bazelisk) as the `bazel` executable so
the version pinned by Envoy is selected automatically.

## Running benchmarks

Run every project:

```sh
./benchmark.sh
```

Run selected projects or override timing settings:

```sh
./benchmark.sh --project demo --warmup 2 --runs 20
```

Give a run a short machine label or supply memory speed when it cannot be
detected automatically:

```sh
./benchmark.sh --machine-label "Development Mac" --memory-speed "6400 MT/s"
```

Without a label, the suite uses the processor name, core count, and memory
size. If memory speed cannot be detected, an interactive run asks for a
free-form value; a non-interactive run records `unknown`.

List configured projects and regenerate this report without benchmarking:

```sh
./benchmark.sh list
./benchmark.sh report
```

Each invocation writes native hyperfine JSON beneath
`results/<machine-key>/run-NNNN/`. The key contains the hardware model, CPU,
physical and logical core counts, memory, OS version, and architecture. Raw
results are intentionally ignored by Git.

## Adding a project

Create `projects/<name>/benchmark.conf` with parallel Bash arrays. Preparation
runs before each warmup and measured invocation and is not included in timing.
An adjacent manifest may define `BENCHMARK_SETUP_COMMAND` as a Bash array. The
suite runs that command before checking for the project directory, allowing it
to download pinned source on first use.

```bash
BENCHMARK_NAMES=("tests" "package")
BENCHMARK_COMMANDS=("./build test" "./build package")
BENCHMARK_PREPARE="./build clean" # optional
BENCHMARK_WARMUP=1                # optional
BENCHMARK_RUNS=10                 # optional
```

CLI timing values override project values, which override suite defaults. The
generated report selects the lowest mean independently for every machine and
command; the table identifies the source run for each displayed bar.
Commands are benchmarked independently. If a command or its preparation step
fails, the suite warns, omits that command's measurement, and continues with
the remaining commands and projects.

## Configured benchmarks

The `demo` project benchmarks two Spring Boot native-image build
paths. Each invocation is preceded by `./mvnw clean`, outside the measured
time:

```sh
# Build a Linux container image containing a native executable
./mvnw spring-boot:build-image -Pnative

# Compile a native executable locally with Oracle GraalVM
./mvnw native:compile -Pnative
```

On first use, the `envoy` project downloads the source archive for Envoy
`v1.39.0` into the ignored `projects/envoy/` directory. It builds the optimized
static Envoy executable with Bazel, preceded by `bazel clean` outside the
measured time:

```sh
bazel build -c opt //source/exe:envoy-static
```

On macOS, the suite also sets the target and host minimum OS to 10.15, as
required by the aligned-allocation APIs used by Envoy and its V8 dependency.

<!-- benchmark-report:start -->
## Benchmark results

_Generated from raw hyperfine JSON by `./benchmark.sh report`. Lower is better; timings are seconds._

### Command: `demo/maven-package-skip-tests`

```mermaid
xychart-beta
    title "demo/maven-package-skip-tests by machine"
    x-axis ["Apple M5 Pro · 18 cores · 24 GiB"]
    y-axis "Seconds" 0 --> 2.003126
    bar [1.821024]
```

### Command: `demo/maven-tests`

```mermaid
xychart-beta
    title "demo/maven-tests by machine"
    x-axis ["Apple M5 Pro · 18 cores · 24 GiB"]
    y-axis "Seconds" 0 --> 26.349138
    bar [23.953762]
```

### Command: `demo/native-compile-linux-container`

```mermaid
xychart-beta
    title "demo/native-compile-linux-container by machine"
    x-axis ["Apple M5 Pro · 18 cores · 24 GiB"]
    y-axis "Seconds" 0 --> 20.814698
    bar [18.922453]
```

### Command: `demo/native-compile-native-oracle-graalvm`

```mermaid
xychart-beta
    title "demo/native-compile-native-oracle-graalvm by machine"
    x-axis ["Apple M5 Pro · 18 cores · 24 GiB"]
    y-axis "Seconds" 0 --> 58.683883
    bar [53.348984]
```

### Machine: Apple M5 Pro · 18 cores · 24 GiB

```mermaid
xychart-beta
    title "Best commands on Apple M5 Pro · 18 cores · 24 GiB"
    x-axis ["demo/maven-package-skip-tests", "demo/maven-tests", "demo/native-compile-linux-container", "demo/native-compile-native-oracle-graalvm"]
    y-axis "Seconds" 0 --> 58.683883
    bar [1.821024,23.953762,18.922453,53.348984]
```

### Selected measurements

| Label | Processor | Physical cores | Logical cores | Memory | Memory speed | OS | Architecture | Benchmark | Run | Mean (s) | Std. dev. (s) |
|---|---|---:|---:|---:|---|---|---|---|---:|---:|---:|
| Apple M5 Pro · 18 cores · 24 GiB | Apple M5 Pro | 18 | 18 | 24 GiB | unknown | macos 26.5.1 | arm64 | `demo/maven-package-skip-tests` | 1 | 1.821024 | 0.000000 |
| Apple M5 Pro · 18 cores · 24 GiB | Apple M5 Pro | 18 | 18 | 24 GiB | unknown | macos 26.5.1 | arm64 | `demo/maven-tests` | 1 | 23.953762 | 0.000000 |
| Apple M5 Pro · 18 cores · 24 GiB | Apple M5 Pro | 18 | 18 | 24 GiB | unknown | macos 26.5.1 | arm64 | `demo/native-compile-linux-container` | 2 | 18.922453 | 14.710315 |
| Apple M5 Pro · 18 cores · 24 GiB | Apple M5 Pro | 18 | 18 | 24 GiB | unknown | macos 26.5.1 | arm64 | `demo/native-compile-native-oracle-graalvm` | 2 | 53.348984 | 4.583431 |
<!-- benchmark-report:end -->
