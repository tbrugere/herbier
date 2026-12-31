# Sourced by scripts/release.sh, scripts/emulator.sh (install) and
# scripts/dev.sh, before Capacitor syncs or builds the plugins. Defines
# functions only.

# apply_patches <repo root>: applies patches/ to node_modules, exit 1 when a
# patch does not apply. `postinstall` applies them on npm ci; this run also
# covers a patches/ change pulled without a reinstall. --error-on-fail:
# outside CI patch-package exits 0 on a failed patch.
apply_patches() {
  if [ ! -x "$1/node_modules/.bin/patch-package" ]; then
    echo "node_modules predates patches/ (no patch-package): run npm ci" >&2
    exit 1
  fi
  (cd "$1" && npx --no-install patch-package --error-on-fail)
}
