#!/usr/bin/env bash
set -euo pipefail

export LC_ALL=C TZ=UTC
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
output_dir="$root/terraform/.terraform"
mkdir -p "$output_dir"
build="$(mktemp -d "$output_dir/lambdas.XXXXXX")"
trap 'rm -rf -- "$build"' EXIT
archive="localledger-lambdas.zip"

npm ci --prefix "$root/platform" --omit=dev --ignore-scripts --no-audit --no-fund
mkdir -p "$build/stage/api" "$build/stage/reports"
cp "$root/platform/api/"{index,ledger,storage}.mjs "$build/stage/api/"
cp "$root/platform/reports/worker.mjs" "$build/stage/reports/"
cp -R "$root/platform/node_modules" "$build/stage/"

(
  cd "$build/stage"
  # Keep ZIP bytes stable across runs for the same files and dependencies.
  find . -type f -exec touch -t 200001010000 {} +
  find . -type f -print | sort | zip -q -X "$build/$archive" -@
)

unzip -q "$build/$archive" -d "$build/check"
(
  cd "$build/check"
  node --input-type=module -e '
    import assert from "node:assert/strict";
    import { handler as api } from "./api/index.mjs";
    import { handler as worker } from "./reports/worker.mjs";

    assert.equal(typeof api, "function");
    assert.equal(typeof worker, "function");
    assert.equal((await api({ routeKey: "GET /api/health" })).statusCode, 200);
    assert.deepEqual(await worker({ Records: [] }), { batchItemFailures: [] });
  '
)

mv "$build/$archive" "$output_dir/$archive"
