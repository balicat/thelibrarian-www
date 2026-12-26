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
# The contact page: the same four answers.
expect thelibrarian.energy /contact 200 ""
expect thelibrarian.energy /contact/ 200 ""
expect www.thelibrarian.energy /contact 301 "https://thelibrarian.energy/contact"
expect thelibrarian.energy /contact/nothing-here 404 ""
# The data page: the same four answers.
expect thelibrarian.energy /data 200 ""
expect thelibrarian.energy /data/ 200 ""
expect www.thelibrarian.energy /data 301 "https://thelibrarian.energy/data"
expect thelibrarian.energy /data/nothing-here 404 ""
# The door of the votes ("I want this") takes a POST and nothing else.
expect thelibrarian.energy /api/want 403 ""
# Over the flood limit the answer is a 429 with a JSON body, not nginx's HTML 503.
codes=""; for _ in $(seq 1 14); do codes="$codes $(curl -s -o /tmp/limited.$$ -w "%{http_code}" -X POST -H "Host: thelibrarian.energy" -H "X-Forwarded-For: 203.0.113.9" -H "Content-Type: application/json" -d '{"id":"x","verdict":"wrong"}' "http://127.0.0.1:$PORT/api/feedback")"; done
if echo "$codes" | grep -q 429 && grep -q '"error"' /tmp/limited.$$; then echo "ok    flood limit answers 429 with JSON"; else echo "WRONG flood limit:$codes"; fail=1; fi
if echo "$codes" | grep -q 503; then echo "WRONG flood limit still answers 503"; fail=1; fi
rm -f /tmp/limited.$$
# Not `grep -q`: it stops reading at the first match, and under pipefail curl then fails on a page longer than the
# pipe holds (seen 26 Dec 2026, when the page passed 96,000 bytes: "the page body is not the page" on a true page).
curl -s -H "Host: thelibrarian.energy" "http://127.0.0.1:$PORT/" | grep "THE LIBRARIAN" > /dev/null || { echo "WRONG the page body is not the page"; fail=1; }
# The questions to try, in groups (23 Dec 2026). Every button inside #examples asks its own text when clicked, so
# the block may hold nothing but questions: the first group open and the others shut, every group with something
# in it, every question short enough for the box, no id twice, and the one button that is not a question outside.
# Since 26 Dec 2026 the first group is Topical, a DATED group above General: it alone opens with a line of text,
# which names the date it is of, and it holds no question of its own: each of its buttons is also a button under a
# subject, each of its rows also a row under a subject, as its line says.
# Since the votes (26 Dec 2026) a row that cannot be asked yet ends with one button "I want this", which is no
# question: it carries the row's code, the first twelve characters of the SHA-256 of the row's question as a reader
# sees it, and the script sends that code and nothing else to /api/want. The questions that ask are the buttons of a
# group's pills, and only those ask.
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
if [g[0] for g in groups][:2] != ["topical", "general"] or [bool(g[1]) for g in groups] != [True] + [False] * (len(groups) - 1):
    bad.append("the first group must be Topical and the only one open, and General the second")
lines_of_text = {gid: re.findall(r'<p class="gabout">(.*?)</p>', inner, re.S) for gid, _, inner in groups}
if [gid for gid, found in lines_of_text.items() if found] != ["topical"] or len(lines_of_text.get("topical", [])) != 1 \
        or sum(len(re.findall(r"<p\b", inner)) for _, _, inner in groups) != 1:
    bad.append("Topical, and no other group, opens with one line of text")
else:
    said = html.unescape(lines_of_text["topical"][0])
    if not re.search(r" in the four weeks to \d{1,2} [A-Z][a-z]+ 20\d\d: ", said):
        bad.append("Topical's line does not say what date it is of")
    if not said.endswith("Each question is also under its subject below."):
        bad.append("Topical's line no longer says that each question is also under its subject")
subjects = [inner for gid, _, inner in groups if gid not in ("topical", "general")]
also_asks = {html.unescape(q) for inner in subjects for q in re.findall(r'<button type="button">(.*?)</button>', inner, re.S)}
also_rows = {html.unescape(q) for inner in subjects for q in re.findall(r'<span class="lq">([^<]+)</span>', inner)}
for gid, _, inner in groups:
    if gid != "topical":
        continue
    for q in (html.unescape(x) for x in re.findall(r'<button type="button">(.*?)</button>', inner, re.S)):
        if q not in also_asks:
            bad.append(f"a Topical question that asks is not a button under a subject: {q[:60]!r}")
    for q in (html.unescape(x) for x in re.findall(r'<span class="lq">([^<]+)</span>', inner)):
        if q not in also_rows:
            bad.append(f"a Topical row is not a row under a subject: {q[:60]!r}")
ids = re.findall(r'\bid="([^"]+)"', page)
twice = sorted({i for i in ids if ids.count(i) > 1})
if twice:
    bad.append(f"an id stands twice: {twice}")
import hashlib
buttons = re.findall(r"<button\b[^>]*>(.*?)</button>", block, re.S)
plain = re.findall(r'<button type="button">(.*?)</button>', block, re.S)
votes = re.findall(r'<button type="button" class="want" data-row="([0-9a-f]{12})" aria-pressed="false">I want this</button>', block)
if len(buttons) != len(plain) + len(votes) or len(plain) < 24:
    bad.append(f"a button in the block is neither a plain question button nor a vote ({len(buttons)} buttons, {len(plain)} plain, {len(votes)} votes)")
in_pills = sum(len(re.findall(r'<button type="button">', p)) for p in re.findall(r'<div class="pills">(.*?)</div>', block, re.S))
if in_pills != len(plain):
    bad.append(f"a question that asks stands outside a group's pills ({len(plain)} of them, {in_pills} in pills)")
voted = re.findall(r'<li><span class="st (?:towards|data)">[^<]*</span><span class="lt"><span class="lq">([^<]+)</span>(?:<span class="ln">[^<]*</span>)?</span>'
                   r'<button type="button" class="want" data-row="([0-9a-f]{12})" aria-pressed="false">I want this</button></li>', block)
if len(voted) != block.count("<li>") or len(voted) != len(votes):
    bad.append(f"a row that cannot be asked yet does not end with its one vote ({block.count('<li>')} rows, {len(voted)} with a vote, {len(votes)} votes)")
for q, code in voted:
    if hashlib.sha256(html.unescape(q).strip().encode("utf-8")).hexdigest()[:12] != code:
        bad.append(f"a vote carries a code that is not its row's: {q[:50]!r}")
want = re.search(r'var wants = document\.querySelectorAll\("#examples button\.want"\)(.*?)\n  var groups = ', page, re.S)
want = re.sub(r"(?m)^\s*//.*$", "", want[1]) if want else ""
script = re.sub(r"(?m)^\s*//.*$", "", "\n".join(re.findall(r"<script>(.*?)</script>", page, re.S)))
if script.count("/api/want") != 1 or want.count("fetch(") != 1 or 'fetch("/api/want", { method: "POST"' not in want \
        or 'body: JSON.stringify({ row: code, by: by || undefined })' not in want \
        or 'var code = w.getAttribute("data-row");' not in want:
    bad.append("a click on a vote must send the row's code, and nothing of the row's text, to /api/want")
if re.search(r"JSON\.stringify\(\{[^}]*\b(?:question|text|q)\b[^}]*\}\)", want):
    bad.append("the vote's body names a text")
if 'body: JSON.stringify({ question: q, session: session, how: road, by: by || undefined })' not in page:
    bad.append("a question no longer says how it came")
if 'A click on "I want this" is kept as a vote for that question, with the time and without your address.' not in page:
    bad.append("the page no longer says that a vote is kept")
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
click = re.search(r'document\.querySelectorAll\("#examples \.pills button"\), function \(b\) \{(.*?)\n  \}\);', page, re.S)
click = re.sub(r"(?m)^\s*//.*$", "", click[1]) if click else ""
if 'addEventListener("click"' not in click or not re.search(r"(?m)^\s*ask\(b\.textContent,", click):
    bad.append("a click on a question no longer asks it")
if 'b.closest("#topical") ? "topical" : b.closest("#general") ? "example" : "group"' not in click:
    bad.append("a click no longer tells the visit counter which kind of group it was in (topical, example, group)")
if "window.scrollTo(0, 0);" not in click:
    bad.append("a click on a question no longer brings the box and the answer back into view")
if "are kept on the server" not in page:
    bad.append("the page no longer says that questions are kept")
if 'document.querySelectorAll("#examples .pills button")' not in page or 'document.querySelectorAll("#examples button")' in page:
    bad.append("the script must ask from the buttons of the groups' pills, and from no other button of the block")
if page.index('id="thread"') > page.index('<div id="examples">'):
    bad.append("the answer must come above the questions: a group can be a long way down the page")
for b in bad:
    print("WRONG the questions to try: " + b)
if not bad:
    print(f"ok    the questions to try: {len(groups)} groups, {len(plain)} questions that ask, {block.count('<li>')} rows that do not, each with its vote")
sys.exit(1 if bad else 0)
PY
curl -sI -H "Host: thelibrarian.energy" "http://127.0.0.1:$PORT/" | grep -qi "content-security-policy" || { echo "WRONG no security headers on the page"; fail=1; }
# The static pages (/forming, /contact, /data): the same bytes at both addresses, as a page, with the headers; the only
# script is the site's visit counter; and everything a page asks the site for is there.
grep -q "What is forming this week" forming/index.html || { echo "WRONG forming/index.html is not the page"; fail=1; }
grep -q 'href="mailto:contact@energyscope.io"' contact/index.html || { echo "WRONG contact/index.html has no address to write to"; fail=1; }
# What is kept of a vote is said where what is kept of a question is said: on the contact page and in llms.txt.
grep -q 'A click on "I want this", beside a question The Librarian cannot answer yet, is kept as a vote for that question, with the time. Your internet address is not kept with it.' contact/index.html || { echo "WRONG the contact page does not say that a vote is kept"; fail=1; }
grep -q 'Also kept: a vote given on the page with "I want this"' llms.txt || { echo "WRONG llms.txt does not say that a vote is kept"; fail=1; }
grep -q 'proxy_pass http://10.100.0.2:8790/want;' nginx.conf || { echo "WRONG the door of the votes does not lead to the service"; fail=1; }
# The pages say of a question and of a vote "your internet address is not kept with them". The service writes none;
# nginx's own log would (the address, the time and the door of every request, in the container's output), and the
# time is in the service's record too. So each door a visitor's question, note or vote comes through, and the answer
# to a flood on them, writes no access line; and the votes have a flood zone of their own, so that quick votes cannot
# use up the questions' allowance. (Read from the file as text: nginx starting above shows that it is a valid file.)
python3 - <<'PY' || fail=1
import re, sys
conf = re.sub(r"(?m)^\s*#.*$", "", open("nginx.conf", encoding="utf-8").read())
bad = []
doors = dict(re.findall(r"(?ms)^    location (?:= )?(\S+) \{\n(.*?)^    \}", conf))
carry = ["/api/ask", "/api/ask/stream", "/api/feedback", "/api/want"]
posted = sorted(d for d, inner in doors.items() if "limit_except POST" in inner)
if posted != sorted(carry):
    bad.append(f"the doors that take a POST are {posted}: each one needs a look at what it logs, and a place in this rule")
for d in carry + ["@limited"]:
    if len(re.findall(r"(?m)^        access_log off;$", doors.get(d, ""))) != 1:
        bad.append(f"the door {d} writes an access line, with the visitor's address and the time")
if re.search(r"access_log\s+(?!off;)", conf):
    bad.append("an access log is named in the file: say here which door it is for and what it writes")
zones = dict(re.findall(r"(?m)^limit_req_zone \$visitor zone=(\w+):1m rate=(\d+r/m);$", conf))
use = {d: re.findall(r"(?m)^        limit_req zone=(\w+) burst=\d+ nodelay;$", doors.get(d, "")) for d in carry}
if sorted(zones) != ["ask", "want"] or use != {"/api/ask": ["ask"], "/api/ask/stream": ["ask"], "/api/feedback": ["ask"], "/api/want": ["want"]}:
    bad.append(f"the flood zones are {sorted(zones)} and the doors use {use}: the votes need a zone of their own, the other three the zone ask")
for b in bad:
    print("WRONG what the proxy keeps: " + b)
if not bad:
    print("ok    what the proxy keeps: no access line on the four doors of a visitor's doings, and the votes in a flood zone of their own")
sys.exit(1 if bad else 0)
PY
# ... and by the log of the container started above. The fourteen notes of the flood check came "from" 203.0.113.9:
# that address is nowhere in the log, not in an access line and not in the error line of the flood limit, and no POST
# to a door has an access line. A page asked for is in it with its address, which shows that the log is the one read.
curl -s -o /dev/null -H "Host: thelibrarian.energy" -H "X-Forwarded-For: 203.0.113.77" "http://127.0.0.1:$PORT/"
sleep 1
logged=$(docker logs "$NAME" 2>&1)
if grep -q '203\.0\.113\.77' <<< "$logged" && ! grep -q '203\.0\.113\.9' <<< "$logged" && ! grep -q '"POST /api/[a-z/]* HTTP/[0-9.]*" [0-9]' <<< "$logged"; then
  echo "ok    the container's log: a page asked for is in it, a POST to a door and its address are not"
else
  echo "WRONG the container's log holds a POST to a door or its visitor's address (or holds no line for a page asked for)"; fail=1
fi
# One of us says so by opening the page as /?by=name. The page must take the name out of the address bar once it has
# read it: a link copied from there would mark every visitor who opens it as one of us, in that browser, for good.
python3 - <<'PY' || fail=1
import re, sys
page = open("index.html", encoding="utf-8").read()
script = re.sub(r"(?m)^\s*//.*$", "", "\n".join(re.findall(r"<script>(.*?)</script>", page, re.S)))
read = re.search(r'if \(saidBy !== null\) \{(.*?)\n    \}', script, re.S)
inner = read[1] if read else ""
ok = ('saidBy = here.searchParams.get("by")' in script and 'here.searchParams.delete("by");' in inner
      and 'history.replaceState(history.state, "", here.pathname + here.search + here.hash);' in inner
      and inner.index('here.searchParams.delete("by");') < inner.index("history.replaceState("))
print("ok    the page takes ?by= out of the address bar once it has read it" if ok
      else "WRONG the page leaves ?by= in the address bar: a copied link would mark every visitor who opens it")
sys.exit(0 if ok else 1)
PY
# The data page is a list of datasets, each once, each with one or more short lines at its right that end in a
# year: "daily from 1980", "front month from 2007", "shares, the oldest from 1962". A row that lost its name or a
# year, a dataset listed twice, or a stated number that is not the number of rows, is a page that says something
# else than it was made to say. (Whether a year is the right one is the page script's work, from the data store.)
python3 - <<'PY' || fail=1
import re, sys
page = open("data/index.html", encoding="utf-8").read()
rows = re.findall(r'<li class="set" data-set="([A-Z_]+)"><span class="what"><b>([^<]+)</b><span>([^<]+)</span></span>'
                  r'<span class="when">((?:<span>[^<]+</span>)+)</span></li>', page)
made = page.count('class="set"')
bad = []
if len(rows) != made or len(rows) < 20:
    bad.append("%d rows, %d of them whole" % (made, len(rows)))
names = [r[0] for r in rows]
if len(set(names)) != len(names):
    bad.append("a dataset stands twice")
said = re.search(r"<p>(\d+) public datasets, listed below", page)
if not said or int(said.group(1)) != len(rows):
    bad.append("the page says %s datasets and lists %d" % (said.group(1) if said else "no number of", len(rows)))
for key, _, _, when in rows:
    for part in re.findall(r"<span>([^<]+)</span>", when):
        year = re.fullmatch(r"[A-Za-z0-9 ,&;-]+? from (\d{4})(?: and (\d{4}))?", part)
        if not year or not all(1850 <= int(y) <= 2100 for y in year.groups() if y):
            bad.append("%s: %r does not end in a year" % (key, part))
for b in bad:
    print("WRONG /data: " + b)
if not bad:
    print("ok    /data lists %d datasets, each once, each start with its year" % len(rows))
sys.exit(1 if bad else 0)
PY
for page in forming contact data; do
  for p in /$page /$page/; do
    curl -s -H "Host: thelibrarian.energy" "http://127.0.0.1:$PORT$p" | cmp -s - $page/index.html || { echo "WRONG $p is not $page/index.html"; fail=1; }
    h=$(curl -sI -H "Host: thelibrarian.energy" "http://127.0.0.1:$PORT$p")
    echo "$h" | grep -qi "^content-type: text/html" || { echo "WRONG $p is not served as a page"; fail=1; }
    echo "$h" | grep -qi "content-security-policy" || { echo "WRONG no security headers on $p"; fail=1; }
    echo "$h" | grep -qi "^cache-control: no-cache" || { echo "WRONG $p may be kept by a browser after it changes"; fail=1; }
  done
  PAGE=$page python3 - <<'PY' || fail=1
import os, re, sys
name = os.environ["PAGE"]
page = open(name + "/index.html", encoding="utf-8").read()
bad = []
if "<script>" in page or len(re.findall(r"<script\b", page)) != 1 or 'src="https://analytics.lostinkalymnos.com/js/script.js"' not in page:
    bad.append("the only script may be the site's visit counter")
local = sorted(set(re.findall(r'(?:href|src)="(/[^"]*)"', page)))
relative = sorted(set(u for u in re.findall(r'(?:href|src)="([^"]*)"', page) if not u.startswith(("/", "https://", "#", "mailto:"))))
if relative:
    bad.append(f"addresses that are not absolute, and would point elsewhere at /{name} and at /{name}/: {relative}")
if 'href="/"' not in page:
    bad.append("no link back to the main page")
# an address to write to is shown as it is: what a reader copies is the text, not the link behind it
for address, shown in re.findall(r'<a\b[^>]*\bhref="mailto:([^"]*)"[^>]*>(.*?)</a>', page, re.S):
    if shown.strip() != address:
        bad.append(f"a link to write to {address} shows {shown.strip()!r}")
print("\n".join(local))
for b in bad:
    print(f"WRONG /{name}: " + b, file=sys.stderr)
sys.exit(1 if bad else 0)
PY
  for u in $(PAGE=$page python3 -c "
import os, re
print(' '.join(sorted(set(re.findall(r'(?:href|src)=\"(/[^\"]*)\"', open(os.environ['PAGE'] + '/index.html', encoding='utf-8').read())))))"); do
    expect thelibrarian.energy "$u" 200 ""
  done
done
# The main page links to both pages, from its header and from its footer, and every address of this site that it
# links to or loads is there. (A link to a page that does not exist was nothing any check here would have seen.)
python3 - <<'PY' || fail=1
import re, sys
page = open("index.html", encoding="utf-8").read()
bad = []
header = page[page.index("<header>"):page.index("</header>")]
footer = page[page.index("<footer>"):page.index("</footer>")]
for where, text in (("header", header), ("footer", footer)):
    for href, words in (("/forming", "What is forming"), ("/data", "Data"), ("/contact", "Contact")):
        if f'<a href="{href}">{words}</a>' not in text:
            bad.append(f"the {where} has no link \"{words}\" to {href}")
for b in bad:
    print("WRONG the main page: " + b)
if not bad:
    print("ok    the main page links to /forming, /data and /contact from its header and its footer")
sys.exit(1 if bad else 0)
PY
for u in $(python3 -c "
import re
print(' '.join(sorted(set(re.findall(r'(?:href|src)=\"(/[^\"]*)\"', open('index.html', encoding='utf-8').read())))))"); do
  expect thelibrarian.energy "$u" 200 ""
done
exit $fail
