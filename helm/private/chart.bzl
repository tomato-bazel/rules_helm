"""`helm_chart` — package a chart directory into a versioned `.tgz` (build action)."""

def _shell_quote(value):
    return "'" + value.replace("'", "'\"'\"'") + "'"

def _helm_chart_impl(ctx):
    chart_yaml = ctx.file.chart_yaml
    chart_dir = chart_yaml.dirname
    helm = ctx.file._helm
    out = ctx.actions.declare_file(ctx.label.name + ".tgz")

    inputs = depset([chart_yaml] + ctx.files.srcs)
    args = [helm.path, chart_dir, out.path, ctx.attr.version, ctx.attr.app_version]
    args.extend([file.path for file in inputs.to_list()])

    # Helm records chart input mtimes in the tar headers. Copy the declared
    # files before setting a fixed timestamp, since sandbox inputs can be symlinks.
    # Set the shell arguments explicitly so both builders bind the same positions.
    command = "set -- " + " ".join([_shell_quote(arg) for arg in args]) + "\n" + """\
set -euo pipefail
helm="$1" chart_dir="$2" out="$3" version="$4" app_version="$5"
shift 5
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
export HOME="$scratch/home"
export HELM_CACHE_HOME="$HOME/cache" HELM_CONFIG_HOME="$HOME/config" HELM_DATA_HOME="$HOME/data"
stage="$scratch/chart"
dest="$scratch/out"
mkdir -p "$HELM_CACHE_HOME" "$HELM_CONFIG_HOME" "$HELM_DATA_HOME" "$stage" "$dest"
for src in "$@"; do
    if [[ "$chart_dir" == "." || -z "$chart_dir" ]]; then
        relative="${src#./}"
    elif [[ "$src" == "$chart_dir/"* ]]; then
        relative="${src#"$chart_dir/"}"
    else
        continue
    fi
    target="$stage/$relative"
    mkdir -p "$(dirname "$target")"
    cp -RL "$src" "$target"
done
TZ=UTC0 find "$stage" -type f -exec touch -t 200001010000 {} +
flags=()
if [[ -n "$version" ]]; then flags+=(--version "$version"); fi
if [[ -n "$app_version" ]]; then flags+=(--app-version "$app_version"); fi
"$helm" package "$stage" --destination "$dest" "${flags[@]}" >/dev/null
cp "$dest"/*.tgz "$out"
"""

    ctx.actions.run_shell(
        inputs = inputs,
        outputs = [out],
        tools = [helm],
        command = command,
        mnemonic = "HelmPackage",
        progress_message = "Packaging Helm chart %s" % ctx.label,
    )
    return [DefaultInfo(files = depset([out]))]

helm_chart = rule(
    implementation = _helm_chart_impl,
    doc = """Package a Helm chart directory into a versioned `.tgz`.

The output is `<name>.tgz`. `srcs` must list every file helm should package
(values.yaml, templates/**, .helmignore, ...) since the action runs in a sandbox
that contains only the declared inputs. Leaf charts only — a chart with subchart
dependencies must have its `charts/` vendored and passed in `srcs`.
""",
    attrs = {
        "chart_yaml": attr.label(
            allow_single_file = ["Chart.yaml"],
            mandatory = True,
            doc = "The chart's Chart.yaml; its directory is the chart root.",
        ),
        "srcs": attr.label_list(
            allow_files = True,
            doc = "All other chart files (values.yaml, templates/**, .helmignore).",
        ),
        "version": attr.string(
            doc = "Chart SemVer (helm --version). Defaults to Chart.yaml's value.",
        ),
        "app_version": attr.string(
            doc = "App version (helm --app-version). Defaults to Chart.yaml's value.",
        ),
        "_helm": attr.label(
            default = "//helm:helm_bin",
            allow_single_file = True,
            cfg = "exec",
        ),
    },
)
