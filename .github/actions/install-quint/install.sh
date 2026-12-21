#!/usr/bin/env bash
# See action.yml, which sets QUINT_VERSION, EVALUATOR_VERSION and EVALUATOR_SHA256.
set -euo pipefail

npm install --global "@informalsystems/quint@$QUINT_VERSION"

wanted=$(sed -n "s/^exports.QUINT_EVALUATOR_VERSION = '\(.*\)';$/\1/p" \
  "$(npm root --global)/@informalsystems/quint/dist/src/rust/binaryManager.js")
if [[ $wanted != "$EVALUATOR_VERSION" ]]; then
  echo "::error::Quint $QUINT_VERSION needs evaluator '$wanted', not $EVALUATOR_VERSION; update .github/actions/install-quint/action.yml"
  exit 1
fi

archive=$(mktemp)
trap 'rm -f "$archive"' EXIT
curl --fail --silent --show-error --location --retry 5 --retry-all-errors --output "$archive" \
  "https://github.com/quint-co/quint/releases/download/evaluator/$EVALUATOR_VERSION/quint_evaluator-x86_64-unknown-linux-gnu.tar.gz"
echo "$EVALUATOR_SHA256  $archive" | sha256sum --check --quiet

# Where Quint looks before downloading.
dir="${QUINT_HOME:-$HOME/.quint}/rust-evaluator-$EVALUATOR_VERSION"
mkdir -p "$dir"
tar -xzf "$archive" -C "$dir"
chmod +x "$dir/quint_evaluator"
echo "Installed Quint $QUINT_VERSION with evaluator $EVALUATOR_VERSION"
