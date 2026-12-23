#!/usr/bin/env bash
# Integration tests with the real tools: dependency-cruiser, ESLint, import-linter, ruff.
# Each of these parts runs only when its tool is found. Else it prints SKIP.
# The first part needs no tool: it uses small stand-ins to test where the size checks read SIZE_STRICT.
#   NODE_TOOLS=<folder with node_modules/.bin/{depcruise,eslint}>  (with typescript-eslint installed)
#   lint-imports and ruff: found on PATH.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root="$here/.."
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkrepo() {
  git init -q -b feat/topic "$1"
  mkdir -p "$1/.harness" "$1/scripts"
  cp "$root/template/scripts/file-length.sh" "$1/scripts/"
}

# ---------- SIZE_STRICT: .harness/harness.env first, then the 0.5 file ----------
s="$tmp/s"
mkrepo "$s"
mkdir -p "$s/.cursor" "$s/backend/.venv/bin" "$s/apps/mobile/node_modules/.bin"
# The stand-ins fail when the check does not allow warnings.
printf '#!/bin/sh\ncase "$*" in *--exit-zero*) exit 0 ;; esac\nexit 1\n' >"$s/backend/.venv/bin/ruff"
printf '#!/bin/sh\ncase "$*" in *"--max-warnings 0"*) exit 1 ;; esac\nexit 0\n' >"$s/apps/mobile/node_modules/.bin/eslint"
chmod +x "$s/backend/.venv/bin/ruff" "$s/apps/mobile/node_modules/.bin/eslint"
for f in fastapi/verify.d/22-fastapi-size.sh expo-rn/verify.d/12-expo-size.sh; do
  size() { (cd "$s" && bash "$root/stacks/$f" >/dev/null 2>&1; echo $?); }
  rm -f "$s/.harness/harness.env" "$s/.cursor/harness.env"
  check "$f: no policy file -> warn only" 0 "$(size)"
  echo SIZE_STRICT=1 >"$s/.cursor/harness.env"
  check "$f: 0.5 file SIZE_STRICT=1 -> exit 1" 1 "$(size)"
  echo SIZE_STRICT=0 >"$s/.harness/harness.env"
  check "$f: .harness file wins" 0 "$(size)"
  echo SIZE_STRICT=1 >"$s/.harness/harness.env"
  rm "$s/.cursor/harness.env"
  check "$f: .harness file SIZE_STRICT=1 -> exit 1" 1 "$(size)"
  echo "SIZE_STRICT=\$(touch $tmp/ran)" >"$s/.harness/harness.env"
  check "$f: the policy file is not executed" "0 no" "$(size) $([ -e "$tmp/ran" ] && echo yes || echo no)"
done

# ---------- Expo: dependency-cruiser and ESLint size rules ----------
nt="${NODE_TOOLS:-}"
if [ -n "$nt" ] && [ -x "$nt/node_modules/.bin/depcruise" ] && [ -x "$nt/node_modules/.bin/eslint" ]; then
  e="$tmp/e"
  mkrepo "$e"
  m="$e/apps/mobile"
  mkdir -p "$m/app" "$m/components" "$m/hooks" "$m/data"
  cp -R "$nt/node_modules" "$m/node_modules"
  cp "$root/stacks/expo-rn/files/apps/mobile/.dependency-cruiser.cjs" "$m/"
  printf 'import tseslint from "typescript-eslint";\nexport default [...tseslint.configs.recommended];\n' >"$m/eslint.config.mjs"
  printf 'export const db = 1;\n' >"$m/data/db.ts"
  printf 'import { db } from "../data/db";\nexport const useDb = () => db;\n' >"$m/hooks/useDb.ts"
  printf 'import { useDb } from "../hooks/useDb";\nexport const x = useDb;\n' >"$m/app/index.ts"
  lay() { (cd "$e" && bash "$root/stacks/expo-rn/verify.d/11-expo-layers.sh" >/dev/null 2>&1; echo $?); }
  check "depcruise: clean layers -> exit 0" 0 "$(lay)"
  printf 'import { db } from "../data/db";\nexport const x = db;\n' >"$m/app/index.ts"
  check "depcruise: UI imports data -> exit 1" 1 "$(lay)"
  printf 'import { x } from "../app/index";\nexport const y = x;\n' >"$m/data/back.ts"
  out=$(cd "$e" && bash "$root/stacks/expo-rn/verify.d/11-expo-layers.sh" 2>&1)
  check "depcruise: names the rule lower-not-to-ui" yes "$(printf '%s' "$out" | grep -q lower-not-to-ui && echo yes || echo no)"
  {
    echo 'export function big(a: number): number {'
    for i in $(seq 1 12); do echo "  if (a === $i) { return $i; }"; done
    echo '  return -1;'
    echo '}'
  } >"$m/components/Big.ts"
  out=$(cd "$e" && bash "$root/stacks/expo-rn/verify.d/12-expo-size.sh" 2>&1)
  rc=$?
  check "eslint size: complexity warning" yes "$(printf '%s' "$out" | grep -q 'complexity of 13' && echo yes || echo no)"
  check "eslint size: warn only -> exit 0" 0 "$rc"
  {
    echo 'export function long(a: number): number {'
    echo '  let s = a;'
    for i in $(seq 1 72); do echo "  s += $i;"; done
    echo '  return s;'
    echo '}'
  } >"$m/components/Long.ts"
  cat >"$m/components/Bad.ts" <<'EOF'
export function f(a: any): number {
  try { return a!.x as number; } catch { }
  // @ts-ignore
  return 1;
}
export async function g(xs: number[]): Promise<void> {
  for (const x of xs) { await Promise.resolve(x); }
}
export function deep(a: number): number {
  if (a > 0) { if (a > 1) { if (a > 2) { if (a > 3) { return 4; } } } }
  return 0;
}
EOF
  out=$(cd "$e" && bash "$root/stacks/expo-rn/verify.d/12-expo-size.sh" 2>&1)
  rc=$?
  for r in max-lines-per-function max-depth no-empty no-await-in-loop @typescript-eslint/no-explicit-any @typescript-eslint/no-non-null-assertion @typescript-eslint/ban-ts-comment; do
    check "eslint invariants: $r warns" yes "$(printf '%s' "$out" | grep -qF "$r" && echo yes || echo no)"
  done
  check "eslint invariants: warn only -> exit 0" 0 "$rc"
  j="$tmp/j"
  mkrepo "$j"
  mkdir -p "$j/apps/mobile"
  cp -R "$nt/node_modules" "$j/apps/mobile/node_modules"
  printf 'export default [];\n' >"$j/apps/mobile/eslint.config.mjs"
  printf 'export function h(a) {\n  try { return a.x; } catch (e) { }\n  return 0;\n}\n' >"$j/apps/mobile/h.mjs"
  out=$(cd "$j" && bash "$root/stacks/expo-rn/verify.d/12-expo-size.sh" 2>&1)
  rc=$?
  check "eslint invariants: no typescript-eslint -> exit 0" 0 "$rc"
  check "eslint invariants: no typescript-eslint -> core rules still run" yes "$(printf '%s' "$out" | grep -q no-empty && echo yes || echo no)"
  check "eslint invariants: no typescript-eslint -> no plugin error" no "$(printf '%s' "$out" | grep -qi 'could not find plugin' && echo yes || echo no)"
  k="$tmp/k"
  mkrepo "$k"
  mkdir -p "$k/apps/mobile/src"
  cp -R "$nt/node_modules" "$k/apps/mobile/node_modules"
  printf 'import tseslint from "typescript-eslint";\nexport default [{ ignores: ["a-ignored.ts"] }, ...tseslint.configs.recommended];\n' >"$k/apps/mobile/eslint.config.mjs"
  printf 'export const x: any = 1;\n' >"$k/apps/mobile/a-ignored.ts"
  printf 'declare module "x";\n' >"$k/apps/mobile/expo-env.d.ts"
  printf 'export const y: any = 2;\n' >"$k/apps/mobile/src/ok.ts"
  out=$(cd "$k" && bash "$root/stacks/expo-rn/verify.d/12-expo-size.sh" 2>&1)
  check "eslint invariants: ignored first ts file still checks src" yes "$(printf '%s' "$out" | grep -qF '@typescript-eslint/no-explicit-any' && echo yes || echo no)"
  echo SIZE_STRICT=1 >"$e/.harness/harness.env"
  check "eslint size: SIZE_STRICT=1 -> exit 1" 1 "$(cd "$e" && bash "$root/stacks/expo-rn/verify.d/12-expo-size.sh" >/dev/null 2>&1; echo $?)"
else
  echo "SKIP  Expo tool tests (set NODE_TOOLS)"
fi

# ---------- FastAPI: import-linter ----------
if command -v lint-imports >/dev/null 2>&1; then
  f="$tmp/f"
  mkrepo "$f"
  b="$f/backend"
  mkdir -p "$b/app/routers" "$b/app/services" "$b/app/repositories"
  cp "$root/stacks/fastapi/files/backend/.importlinter" "$b/"
  for d in app app/routers app/services app/repositories; do touch "$b/$d/__init__.py"; done
  echo 'from app.services import users' >"$b/app/routers/users.py"
  echo 'from app.repositories import users' >"$b/app/services/users.py"
  echo 'X = 1' >"$b/app/repositories/users.py"
  li() { (cd "$f" && bash "$root/stacks/fastapi/verify.d/21-fastapi-layers.sh" >/dev/null 2>&1; echo $?); }
  check "import-linter: clean layers -> exit 0" 0 "$(li)"
  echo 'from app.routers import users' >"$b/app/repositories/bad.py"
  check "import-linter: repository imports router -> exit 1" 1 "$(li)"
  rm "$b/app/repositories/bad.py"
  rmdir "$b/app/repositories" 2>/dev/null || rm -r "$b/app/repositories"
  sed -i.bak 's/^from app.repositories import users$/X = 2/' "$b/app/services/users.py"
  check "import-linter: missing optional layer -> exit 0" 0 "$(li)"
else
  echo "SKIP  import-linter tests (lint-imports not on PATH)"
fi

# ---------- FastAPI: ruff C901 ----------
if command -v ruff >/dev/null 2>&1; then
  g="$tmp/g"
  mkrepo "$g"
  mkdir -p "$g/backend"
  {
    echo 'def f(a):'
    for i in $(seq 1 12); do printf '    if a == %s:\n        return %s\n' "$i" "$i"; done
    echo '    return -1'
  } >"$g/backend/cx.py"
  out=$(cd "$g" && bash "$root/stacks/fastapi/verify.d/22-fastapi-size.sh" 2>&1)
  rc=$?
  check "ruff C901: complexity reported" yes "$(printf '%s' "$out" | grep -q C901 && echo yes || echo no)"
  check "ruff C901: warn only -> exit 0" 0 "$rc"
  cat >"$g/backend/bad.py" <<'EOF'
from typing import Any


def f(a: Any) -> int:
    try:
        return int(a)
    except:
        return 0


def g() -> None:
    try:
        print(1)
    except Exception:
        pass


X: int = "a"  # type: ignore
EOF
  {
    echo 'def many() -> int:'
    echo '    s = 0'
    for i in $(seq 1 55); do echo "    s += $i"; done
    echo '    return s'
  } >"$g/backend/many.py"
  out=$(cd "$g" && bash "$root/stacks/fastapi/verify.d/22-fastapi-size.sh" 2>&1)
  rc=$?
  for r in ANN401 E722 S110 PGH003 PLR0915; do
    check "ruff invariants: $r reported" yes "$(printf '%s' "$out" | grep -q "$r" && echo yes || echo no)"
  done
  check "ruff invariants: warn only -> exit 0" 0 "$rc"
  echo SIZE_STRICT=1 >"$g/.harness/harness.env"
  check "ruff C901: SIZE_STRICT=1 -> exit 1" 1 "$(cd "$g" && bash "$root/stacks/fastapi/verify.d/22-fastapi-size.sh" >/dev/null 2>&1; echo $?)"
else
  echo "SKIP  ruff tests (ruff not on PATH)"
fi

finish
