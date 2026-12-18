#!/usr/bin/env bash
# Fixture tests for the per-user layer and image helper scripts. Needs bash, git
# and coreutils only; writes under a temporary HOME. Run: bash tests/linux.sh
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
cd "$test_root"

for file in "$root/setup" "$root"/bin/* "$root"/{lib,install,windows,image,tests}/*.sh \
  "$root"/image/rootfs/usr/local/bin/* "$root"/image/rootfs/usr/local/lib/dotfiles/*; do
  bash -n "$file" || fail "syntax: $file"
done
"$root/setup" help >/dev/null

export HOME="$test_root/home" DOTFILES_TEST_MODE=1
mkdir -p "$HOME"
work='work|~/src/work/|Work Person|person@work.example|person-work|ssh-ed25519 AAAAFIXTURE'
personal='personal|~/src/personal/,~/src/oss/|Personal Person|person@example.com|person'

# Dry run writes nothing.
"$root/setup" install --non-interactive --identity "$work" --dry-run > dry
test ! -e "$HOME/.config" || fail "dry run wrote config"

# Validation.
for bad in 'Bad|~/x/|N|e@x' 'ok|~/x/|N|no-at-sign' 'ok|~/x/|N|e@x|bad user' 'ok|~/x/|N|e@x|u|not-a-key'; do
  if "$root/setup" install --non-interactive --identity "$bad" >/dev/null 2>&1; then fail "accepted identity: $bad"; fi
done
if "$root/setup" install --non-interactive >/dev/null 2>&1; then fail "accepted no identity at all"; fi
if "$root/setup" install --non-interactive --git-email a@b --with ruby >/dev/null 2>&1; then fail "accepted unknown runtime"; fi
for retired in --docker --tools --profile; do
  if "$root/setup" install "$retired" x >/dev/null 2>&1; then fail "accepted retired $retired"; fi
done

# First install keeps user rc content and writes folder identities.
printf '# user zsh content\n' > "$HOME/.zshrc"
"$root/setup" install --non-interactive --identity "$work" \
  --identity-base64 "$(printf '%s' "$personal" | base64 -w0)" --with node > first
grep -q '# user zsh content' "$HOME/.zshrc" || fail "lost user zsh content"
test "$(grep -c '# >>> dotfiles managed >>>' "$HOME/.zshrc")" = 1 || fail "managed block count"
grep -qx node "$HOME/.config/dotfiles/selected-tools" || fail "runtime not saved"
mkdir -p "$HOME/.local/share/mise/shims"
for rc in .zshenv .profile; do grep -q 'shell/env.sh' "$HOME/$rc" || fail "$rc lacks env.sh"; done
PATH=/usr/bin:/bin bash -c '. "$HOME/.profile"; [[ ":$PATH:" == *":$HOME/.local/share/mise/shims:"* ]]' || fail "login PATH lacks mise shims"
test -d "$HOME/src/work" && test -d "$HOME/src/oss" || fail "identity dirs not created"

# Git resolves identity by folder; outside them, no email (useConfigOnly).
for d in "$HOME/src/work/repo" "$HOME/src/oss/repo" "$HOME/elsewhere"; do git init -q "$d"; done
test "$(git -C "$HOME/src/work/repo" config user.email)" = person@work.example || fail "work email"
test "$(git -C "$HOME/src/work/repo" config credential.https://github.com.username)" = person-work || fail "work gh user"
test "$(git -C "$HOME/src/work/repo" config commit.gpgsign)" = true || fail "work signing"
signers="$(git -C "$HOME/elsewhere" config gpg.ssh.allowedSignersFile)"
grep -qx 'person@work.example namespaces="git" ssh-ed25519 AAAAFIXTURE' "$signers" || fail "allowed_signers lacks the work key"
! grep -q 'person@example.com' "$signers" || fail "allowed_signers lists an identity without a key"
test "$(git -C "$HOME/src/oss/repo" config user.email)" = person@example.com || fail "second dir of personal"
test -z "$(git -C "$HOME/src/oss/repo" config commit.gpgsign || true)" || fail "personal should not sign"
test -z "$(git -C "$HOME/elsewhere" config user.email || true)" || fail "identity leaked outside folders"
test "$(git -C "$HOME/elsewhere" config user.useConfigOnly)" = true || fail "useConfigOnly"
git -C "$HOME/src/oss/repo" -c commit.gpgsign=false commit -q --allow-empty -m t || fail "commit in identity folder"
if git -C "$HOME/elsewhere" commit -q --allow-empty -m t 2>/dev/null; then fail "commit outside identity folders"; fi
# Linked worktrees resolve through the main repository's gitdir.
git -C "$HOME/src/oss/repo" worktree add -q "$test_root/wt" 2>/dev/null
test "$(git -C "$test_root/wt" config user.email)" = person@example.com || fail "worktree identity"

# Credential routing: each identity folder gets its own gh account's token.
mkdir -p "$test_root/fakegh"
cat > "$test_root/fakegh/gh" <<'EOF'
#!/usr/bin/env bash
# fake: gh auth token --hostname H --user U  ->  tok-U
if [[ "$1 $2 $3 $5" == "auth token --hostname --user" ]]; then printf 'tok-%s\n' "$6"; exit 0; fi
exit 1
EOF
chmod +x "$test_root/fakegh/gh"
cred() { (cd "$1" && printf 'protocol=https\nhost=github.com\n\n' | DOTFILES_GH="$test_root/fakegh/gh" GIT_TERMINAL_PROMPT=0 git credential fill 2>/dev/null); }
cred "$HOME/src/work/repo" | grep -qx 'password=tok-person-work' || fail "work repo did not get the work account token"
cred "$HOME/src/oss/repo" | grep -qx 'password=tok-person' || fail "personal repo did not get the personal account token"
cred "$HOME/src/oss/repo" | grep -qx 'username=person' || fail "personal repo username"

# Rerun without options keeps identities and runtimes; one managed block.
"$root/setup" install --non-interactive > second
test "$(grep -c '# >>> dotfiles managed >>>' "$HOME/.zshrc")" = 1 || fail "managed block duplicated"
test "$(git -C "$HOME/src/work/repo" config user.email)" = person@work.example || fail "identity lost on rerun"
grep -qx node "$HOME/.config/dotfiles/selected-tools" || fail "runtime lost on rerun"

# A default identity applies outside folders and is overridden inside them.
"$root/setup" install --non-interactive --git-name Default --git-email default@example.com > third
test "$(git -C "$HOME/elsewhere" config user.email)" = default@example.com || fail "default identity"
test "$(git -C "$HOME/src/work/repo" config user.email)" = person@work.example || fail "folder override"
"$root/setup" install --non-interactive --without node > fourth
! grep -qx node "$HOME/.config/dotfiles/selected-tools" || fail "--without"

# dotfiles-winbin: %VAR% expansion, candidates, Windows backslashes.
mkdir -p "$test_root/bin" "$test_root/mnt/c/Program Files/App" "$test_root/mnt/c/Users/A B/AppData/Local/Tool"
touch "$test_root/mnt/c/Program Files/App/app.exe" "$test_root/mnt/c/Users/A B/AppData/Local/Tool/t.exe"
cat > "$test_root/bin/wslpath" <<EOF
#!/usr/bin/env bash
p="\${2//\\\\//}"; printf '%s/mnt/%s%s' "$test_root" "\$(tr A-Z a-z <<< "\${p:0:1}")" "\${p:2}"
EOF
chmod +x "$test_root/bin/wslpath"
sed -e "s#/etc/dotfiles/windows.env#$test_root/windows.env#" -e "s#/etc/dotfiles/winbin.list#$test_root/winbin.list#" \
  -e "s#/etc/dotfiles/winbin.d#$test_root/winbin.d#" "$root/image/rootfs/usr/local/bin/dotfiles-winbin" > "$test_root/winbin"
printf 'ProgramFiles=C:\\Program Files\nLOCALAPPDATA=C:\\Users\\A B\\AppData\\Local\n' > "$test_root/windows.env"
cat > "$test_root/winbin.list" <<'EOF'
# comment
app.exe = %MISSING%\x.exe | %ProgramFiles%\App\app.exe
tool = %LOCALAPPDATA%\Nope\t.exe | %LOCALAPPDATA%\Tool\t.exe
absent = %ProgramFiles%\Absent\a.exe
EOF
PATH="$test_root/bin:$PATH" bash "$test_root/winbin" --list > winbin.out
grep -q "^app.exe .*/mnt/c/Program Files/App/app.exe$" winbin.out || fail "winbin candidate fallback"
grep -q "^tool .*/mnt/c/Users/A B/AppData/Local/Tool/t.exe$" winbin.out || fail "winbin spaces/backslashes"
grep -q "^absent .*(not found)$" winbin.out || fail "winbin missing target"
# Link mode (not just --list): run against a scratch target directory.
sed -i -e "s#^target_dir=/usr/local/bin#target_dir=$test_root/links#" -e "s#^state=/var/lib/dotfiles/winbin.managed#state=$test_root/state/winbin.managed#" \
  -e 's#^\[\[ "\$EUID" == 0 \]\] ||.*#:#' "$test_root/winbin"
mkdir -p "$test_root/links"
PATH="$test_root/bin:$PATH" bash "$test_root/winbin" > /dev/null
test -x "$test_root/links/app.exe" && test -x "$test_root/links/tool" || fail "winbin did not create wrappers"
grep -qF 'exec /' "$test_root/links/tool" && grep -qF 'A\ B' "$test_root/links/tool" || fail "wrapper target not quoted"
chmod +x "$test_root/mnt/c/Users/A B/AppData/Local/Tool/t.exe"
"$test_root/links/tool" >/dev/null 2>&1 || fail "wrapper did not run its target"
printf '#!/bin/sh\necho mine\n' > "$test_root/links/app.exe.keep"; cp "$test_root/links/app.exe.keep" "$test_root/links/absent"
PATH="$test_root/bin:$PATH" bash "$test_root/winbin" > /dev/null 2>&1
grep -q mine "$test_root/links/absent" || fail "winbin touched an unmanaged file"
rm -f "$test_root/links/absent" "$test_root/links/app.exe.keep"
test ! -e "$test_root/links/absent" || fail "winbin linked a missing target"
sed -i '/^tool = /d' "$test_root/winbin.list"
PATH="$test_root/bin:$PATH" bash "$test_root/winbin" > /dev/null
test ! -e "$test_root/links/tool" || fail "winbin kept a stale link"

echo 'PASS: setup fixtures (identities, reruns, validation) and dotfiles-winbin'
