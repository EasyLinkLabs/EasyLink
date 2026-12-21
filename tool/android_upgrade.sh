#!/usr/bin/env bash
# Only run on the disposable, unprivileged CI emulator host. No release
# credentials or private signing material are provided to this job.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]
[[ "$GITHUB_REPOSITORY" == EasyLinkLabs/EasyLink && "$GITHUB_REF" == refs/heads/main ]]
cd "$RUNNER_TEMP"
apk=EasyLink-Android.apk
[[ -s "$apk" && ! -L "$apk" && ! -e baseline.apk ]]
gh api "repos/$GITHUB_REPOSITORY/releases/latest" > latest.json
unset GH_TOKEN
tag=$(jq -er 'select(.draft==false and .prerelease==false) | .tag_name' latest.json)
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
url="https://github.com/$GITHUB_REPOSITORY/releases/download/$tag/$apk"
digest=$(jq -er --arg url "$url" --arg file "$apk" '
  [.assets[] | select(.name==$file and .state=="uploaded" and .browser_download_url==$url)]
  | if length == 1 then .[0].digest else error("Unexpected baseline") end' latest.json)
[[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]]
curl --fail --silent --show-error --proto '=https' --retry 3 --max-time 180 -L "$url" -o baseline.apk
echo "${digest#sha256:}  baseline.apk" | sha256sum --check -
tools=$(find "$ANDROID_HOME/build-tools" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -1)
"$tools/apksigner" verify baseline.apk
if [[ "$tag" == v0.8.0 ]]; then
  # Only this specific public build predates our fixed key. Do not sign a
  # historical binary with a production key. Make two disposable test copies
  # in this runner, never publish either or persist the rehearsal key.
  [[ "$digest" == sha256:7f05777a229713c50dddaf3131fc083ce7c56c79ed78a19eb1e512b5b36581a2 ]]
  umask 077
  dir=$(mktemp -d "$RUNNER_TEMP/upgrade.XXXXXXXX")
  trap 'rm -rf -- "$dir"' EXIT
  CI_PASSWORD=$(openssl rand -hex 32)
  export CI_PASSWORD
  keytool -genkeypair -keystore "$dir/test.p12" -storetype PKCS12 \
    -keyalg RSA -keysize 2048 -alias test -validity 2 -dname 'CN=Disposable upgrade test' \
    -storepass:env CI_PASSWORD -keypass:env CI_PASSWORD
  for file in baseline.apk "$apk"; do
    "$tools/apksigner" sign --ks "$dir/test.p12" --ks-pass env:CI_PASSWORD \
      --ks-key-alias test --v4-signing-enabled false --out "$dir/$file" "$file"
    mv "$dir/$file" "$file"
  done
  unset CI_PASSWORD
  echo '### 同签名升级演练 · 仅使用一次性测试副本，不代表旧版可以直接升级' >> "$GITHUB_STEP_SUMMARY"
else
  # Any later published release must be upgradeable as-is. probe.py checks
  # package, certificate equality and increasing build numbers before adb.
  echo "### 公开版 $tag → 本次原始 APK 覆盖升级" >> "$GITHUB_STEP_SUMMARY"
fi
echo "EASYLINK_BASELINE_APK=$RUNNER_TEMP/baseline.apk" >> "$GITHUB_ENV"
