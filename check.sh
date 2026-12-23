#!/usr/bin/env bash
# Run before every push to this repo: starts nginx with this config and asks it for the page under each
# host name. `nginx -t` checks syntax only; on 18 Nov 2026 a syntactically valid config sent the bare
# domain to the www redirect and the site looped for half an hour.
#   ./check.sh            needs docker; exits 1 on any wrong answer
set -euo pipefail
cd "$(dirname "$0")"
# The page is one inline script. If it does not parse, none of it runs and no question can be asked, in any
# browser. On 19 Nov 2026 a sentence with double quotes inside a double-quoted string was committed, and nothing
# here would have seen it: every check below asks nginx for bytes, none reads them as a program. Needs node.
python3 - > /tmp/page-script.$$.js <<'PY'
import re, sys
found = re.findall(r"<script>(.*?)</script>", open("index.html", encoding="utf-8").read(), flags=re.S)
if not found:
    sys.exit("no inline script found in index.html")
print("\n;\n".join(found))
PY
if node --check /tmp/page-script.$$.js; then echo "ok    the page's script parses"; else echo "WRONG the page's script does not parse"; rm -f /tmp/page-script.$$.js; exit 1; fi
rm -f /tmp/page-script.$$.js
NAME=thelib-check-$$; PORT=${PORT:-8798}
docker build -q -t "$NAME" . > /dev/null
docker run -d --rm --name "$NAME" -p "127.0.0.1:$PORT:80" "$NAME" > /dev/null
trap 'docker stop "$NAME" > /dev/null 2>&1; docker rmi "$NAME" > /dev/null 2>&1 || true' EXIT
for _ in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null "http://127.0.0.1:$PORT/" && break; sleep 1; done
fail=0
expect() {  # host, path, wanted status, wanted redirect target ("" = none)
  got=$(curl -s -o /dev/null -w "%{http_code} %{redirect_url}" -H "Host: $1" "http://127.0.0.1:$PORT$2")
  want="$3 $4"
  if [ "$got" = "$want" ]; then echo "ok    $1$2 -> $got"; else echo "WRONG $1$2 -> $got (wanted $want)"; fail=1; fi
}
expect thelibrarian.energy / 200 ""
expect thelibrarian.energy /favicon-32.png 200 ""
expect www.thelibrarian.energy / 301 "https://thelibrarian.energy/"
expect www.thelibrarian.energy /x 301 "https://thelibrarian.energy/x"
expect 10.0.0.9 / 200 ""
expect thelibrarian.energy /llms.txt 200 ""
# The page "What is forming this week": at /forming with no redirect, and at /forming/.
expect thelibrarian.energy /forming 200 ""
expect thelibrarian.energy /forming/ 200 ""
expect www.thelibrarian.energy /forming 301 "https://thelibrarian.energy/forming"
expect thelibrarian.energy /forming/nothing-here 404 ""
# Over the flood limit the answer is a 429 with a JSON body, not nginx's HTML 503.
codes=""; for _ in $(seq 1 14); do codes="$codes $(curl -s -o /tmp/limited.$$ -w "%{http_code}" -X POST -H "Host: thelibrarian.energy" -H "X-Forwarded-For: 203.0.113.9" -H "Content-Type: application/json" -d '{"id":"x","verdict":"wrong"}' "http://127.0.0.1:$PORT/api/feedback")"; done
if echo "$codes" | grep -q 429 && grep -q '"error"' /tmp/limited.$$; then echo "ok    flood limit answers 429 with JSON"; else echo "WRONG flood limit:$codes"; fail=1; fi
if echo "$codes" | grep -q 503; then echo "WRONG flood limit still answers 503"; fail=1; fi
rm -f /tmp/limited.$$
curl -s -H "Host: thelibrarian.energy" "http://127.0.0.1:$PORT/" | grep -q "THE LIBRARIAN" || { echo "WRONG the page body is not the page"; fail=1; }
# The questions to try, in groups (23 Dec 2026). Every button inside #examples asks its own text when clicked, so
# the block may hold nothing but questions: the first group open and the others shut, every group with something
# in it, every question short enough for the box, no id twice, and the one button that is not a question outside.
# The counts beside a group's title are counted again here; a row's label is the one of its class; no question is
# both a button and a row that cannot be asked; a click still asks. (The words are read from the page as text: a
# browser test, not this, shows that a click works.)
python3 - <<'PY' || fail=1
import html, re, sys
page = open("index.html", encoding="utf-8").read()
bad = []
if page.count('<div id="examples">') != 1 or page.count('<p class="limits">') != 1:
    sys.exit("WRONG the page has no single block of questions to try")
block = page[page.index('<div id="examples">'):page.index('<p class="limits">')]
groups = re.findall(r'<details class="grp" id="([\w-]+)"( open)?>(.*?)</details>', block, re.S)
if len(groups) < 2 or block.count("<details") != len(groups) or block.count("</details>") != len(groups):
    bad.append(f"the groups are not whole: {len(groups)} read, {block.count('<details')} opened, {block.count('</details>')} closed")
if [g[0] for g in groups][:1] != ["general"] or [bool(g[1]) for g in groups] != [True] + [False] * (len(groups) - 1):
    bad.append("the first group must be General and the only one open")
ids = re.findall(r'\bid="([^"]+)"', page)
twice = sorted({i for i in ids if ids.count(i) > 1})
if twice:
    bad.append(f"an id stands twice: {twice}")
buttons = re.findall(r"<button\b[^>]*>(.*?)</button>", block, re.S)
plain = re.findall(r'<button type="button">(.*?)</button>', block, re.S)
if len(buttons) != len(plain) or len(plain) < 24:
    bad.append(f"a button in the block is not a plain question button ({len(buttons)} buttons, {len(plain)} plain)")
for q in plain:
    text = html.unescape(q)
    if not 0 < len(text) <= 300 or text != text.strip() or "<" in q:
        bad.append(f"not a question the box can take: {q[:60]!r}")
for gid, _, inner in groups:
    if '<div class="pills">' not in inner and '<ul class="later">' not in inner:
        bad.append(f"the group {gid} is empty")
    if inner.count('<li>') != len(re.findall(r'<li><span class="st (?:towards|data)">(?:Working on|Needs data)</span><span class="lt"><span class="lq">[^<]+</span>', inner)):
        bad.append(f"a row of the group {gid} is not a label and a question")
TAG = {"towards": "Working on", "data": "Needs data"}
asked, rows_seen = set(), set()
for gid, _, inner in groups:
    qs = [html.unescape(q) for q in re.findall(r'<button type="button">(.*?)</button>', inner, re.S)]
    rows = [(c, label, html.unescape(q)) for c, label, q in re.findall(
        r'<li><span class="st (\w+)">([^<]*)</span><span class="lt"><span class="lq">([^<]+)</span>', inner)]
    for c, label, q in rows:
        if TAG.get(c) != label:
            bad.append(f"in the group {gid} a row is marked {label!r} and drawn as {c!r}: {q[:50]!r}")
    n = {c: sum(r[0] == c for r in rows) for c in TAG}
    holds = " &middot; ".join(([f"{len(qs)} to ask"] if qs else []) + ([f"{n['towards']} working on"] if n["towards"] else [])
                              + ([f"{n['data']} needs data"] if n["data"] else []))
    says = re.findall(r'<span class="gc">(.*?)</span>', inner)
    if says != [holds]:
        bad.append(f"the counts beside the title of the group {gid} say {says}, and the group holds {holds!r}")
    texts = qs + [q for _, _, q in rows]
    if len(set(texts)) != len(texts):
        bad.append(f"a question stands twice in the group {gid}")
    asked.update(qs)
    rows_seen.update(q for _, _, q in rows)
if asked & rows_seen:
    bad.append(f"a question is both a button and a row that cannot be asked: {sorted(asked & rows_seen)[:3]}")
if page.count('id="gall"') != 1 or 'id="gall"' in block:
    bad.append("the button that opens all groups must stand once, outside the questions")
if not re.search(r'<button\b[^>]*\bid="gall"[^>]*\shidden>', page) or not re.search(r"(?m)^\s*all\.hidden = false;", page):
    bad.append("the button that opens all groups must be hidden until the script shows it")
click = re.search(r'document\.querySelectorAll\("#examples button"\), function \(b\) \{(.*?)\n  \}\);', page, re.S)
click = re.sub(r"(?m)^\s*//.*$", "", click[1]) if click else ""
if 'addEventListener("click"' not in click or not re.search(r"(?m)^\s*ask\(b\.textContent,", click):
    bad.append("a click on a question no longer asks it")
if "window.scrollTo(0, 0);" not in click:
    bad.append("a click on a question no longer brings the box and the answer back into view")
if "are kept on the server" not in page:
    bad.append("the page no longer says that questions are kept")
if 'document.querySelectorAll("#examples button")' not in page:
    bad.append("the script no longer asks from the buttons of the block")
if page.index('id="thread"') > page.index('<div id="examples">'):
    bad.append("the answer must come above the questions: a group can be a long way down the page")
for b in bad:
    print("WRONG the questions to try: " + b)
if not bad:
    print(f"ok    the questions to try: {len(groups)} groups, {len(plain)} questions that ask, {block.count('<li>')} rows that do not")
sys.exit(1 if bad else 0)
PY
curl -sI -H "Host: thelibrarian.energy" "http://127.0.0.1:$PORT/" | grep -qi "content-security-policy" || { echo "WRONG no security headers on the page"; fail=1; }
# /forming: the same bytes at both addresses, as a page, with the headers; and everything it asks the site for is there.
for p in /forming /forming/; do
  curl -s -H "Host: thelibrarian.energy" "http://127.0.0.1:$PORT$p" | cmp -s - forming/index.html || { echo "WRONG $p is not forming/index.html"; fail=1; }
  h=$(curl -sI -H "Host: thelibrarian.energy" "http://127.0.0.1:$PORT$p")
  echo "$h" | grep -qi "^content-type: text/html" || { echo "WRONG $p is not served as a page"; fail=1; }
  echo "$h" | grep -qi "content-security-policy" || { echo "WRONG no security headers on $p"; fail=1; }
  echo "$h" | grep -qi "^cache-control: no-cache" || { echo "WRONG $p may be kept by a browser after a new edition"; fail=1; }
done
grep -q "What is forming this week" forming/index.html || { echo "WRONG forming/index.html is not the page"; fail=1; }
python3 - <<'PY' || fail=1
import re, sys
page = open("forming/index.html", encoding="utf-8").read()
bad = []
if "<script>" in page or len(re.findall(r"<script\b", page)) != 1 or 'src="https://analytics.lostinkalymnos.com/js/script.js"' not in page:
    bad.append("the only script may be the site's visit counter")
local = sorted(set(re.findall(r'(?:href|src)="(/[^"]*)"', page)))
relative = sorted(set(u for u in re.findall(r'(?:href|src)="([^"]*)"', page) if not u.startswith(("/", "https://", "#"))))
if relative:
    bad.append(f"addresses that are not absolute, and would point elsewhere at /forming and at /forming/: {relative}")
print("\n".join(local))
for b in bad:
    print("WRONG /forming: " + b, file=sys.stderr)
sys.exit(1 if bad else 0)
PY
for u in $(python3 -c "
import re
print(' '.join(sorted(set(re.findall(r'(?:href|src)=\"(/[^\"]*)\"', open('forming/index.html', encoding='utf-8').read())))))"); do
  expect thelibrarian.energy "$u" 200 ""
done
exit $fail
