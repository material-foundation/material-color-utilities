#!/usr/bin/env bash
# Copyright 2026 Google LLC
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

set -euo pipefail
umask 077

AR_PROJECT="oss-exit-gate-prod"
AR_LOCATION="us"
AR_REPO="material-color-utilities--npm"
REGISTRY_HOST="us-npm.pkg.dev/${AR_PROJECT}/${AR_REPO}"
REGISTRY_URL="https://${REGISTRY_HOST}/"
MANIFEST_BUCKET="gs://oss-exit-gate-prod-projects-bucket/material-color-utilities/npm/manifests"

work_dir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/mcu-exit-gate.XXXXXX")"
trap 'rm -rf "${work_dir}"' EXIT

pkg_name="$(jq -er '.name' package.json)"
pkg_version="$(jq -er '.version' package.json)"
if [ "${pkg_name}" != "@material/material-color-utilities" ]; then
  echo "Unexpected package name '${pkg_name}'" >&2
  exit 1
fi

npm run build

pack_dir="${work_dir}/pack"
mkdir -p "${pack_dir}"
npm pack --ignore-scripts --pack-destination "${pack_dir}" >/dev/null
shopt -s nullglob
tarballs=("${pack_dir}"/*.tgz)
if [ "${#tarballs[@]}" -ne 1 ]; then
  echo "Expected exactly 1 packed tarball in ${pack_dir}, found ${#tarballs[@]}" >&2
  exit 1
fi
tarball="${tarballs[0]}"
tar_entries="$(tar -tzf "${tarball}")"
if ! printf '%s\n' "${tar_entries}" | grep -Fxq 'package/index.js'; then
  echo "Expected built entry package/index.js in tarball: ${tarball}" >&2
  exit 1
fi
if printf '%s\n' "${tar_entries}" | grep -Eq '(^|/)(gha-creds-[^/]*\.json|\.npmrc|manifest\.json)$'; then
  echo "Unexpected credential or manifest file detected in tarball: ${tarball}" >&2
  exit 1
fi

# Remove only a previously staged copy of this exact version, if any.
existing_pkg="$(gcloud artifacts packages list \
  --project="${AR_PROJECT}" \
  --location="${AR_LOCATION}" \
  --repository="${AR_REPO}" \
  --format=json | jq -r --arg pkg "${pkg_name}" \
    '.[] | select(.name == $pkg or (.name | endswith("/packages/" + $pkg)) or (.name | endswith("/packages/" + ($pkg | @uri)))) | .name')"

if [ -n "${existing_pkg}" ]; then
  existing_ver="$(gcloud artifacts versions list \
    --project="${AR_PROJECT}" \
    --location="${AR_LOCATION}" \
    --repository="${AR_REPO}" \
    --package="${pkg_name}" \
    --format=json | jq -r --arg ver "${pkg_version}" \
      '.[] | select(.name == $ver or (.name | endswith("/versions/" + $ver)) or (.name | endswith("/versions/" + ($ver | @uri)))) | .name')"
  if [ -n "${existing_ver}" ]; then
    gcloud artifacts versions delete "${pkg_version}" \
      --project="${AR_PROJECT}" \
      --location="${AR_LOCATION}" \
      --repository="${AR_REPO}" \
      --package="${pkg_name}" \
      --delete-tags \
      --quiet
  fi
fi

ACCESS_TOKEN="$(gcloud auth print-access-token)"
if [ -z "${ACCESS_TOKEN}" ]; then
  echo "Failed to obtain OAuth access token from gcloud." >&2
  exit 1
fi
if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
  echo "::add-mask::${ACCESS_TOKEN}"
fi

npmrc_path="${work_dir}/exit-gate.npmrc"
manifest_path="${work_dir}/manifest.json"
cat <<NPMRC > "${npmrc_path}"
registry=${REGISTRY_URL}
//${REGISTRY_HOST}/:_authToken=${ACCESS_TOKEN}
//${REGISTRY_HOST}/:always-auth=true
NPMRC

NPM_CONFIG_USERCONFIG="${npmrc_path}" npm publish "${tarball}" \
  --ignore-scripts \
  --registry="${REGISTRY_URL}" \
  --access public \
  --provenance=false

jq -n \
  --arg pkg "${pkg_name}" \
  --arg ver "${pkg_version}" \
  '{
    publish_all: false,
    publishing_groups: [
      {
        packages: [
          { name: $pkg, version: $ver }
        ]
      }
    ]
  }' > "${manifest_path}"

timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
gcloud storage cp --if-generation-match=0 \
  "${manifest_path}" \
  "${MANIFEST_BUCKET}/manifest-${pkg_version}-${timestamp}-$$.json"

echo "Release manifest uploaded for ${pkg_name}@${pkg_version}. npm publication will complete asynchronously."
