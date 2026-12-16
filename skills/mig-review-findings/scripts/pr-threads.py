"""GitHub reads and reply receipts for pr-threads.sh. Keep review text in memory."""
import hashlib
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path


FIELDS = """
fragment Identity on PullRequest { id number state headRefOid repository{nameWithOwner} }
fragment Conversation on PullRequestReviewThread {
  id isResolved comments(first:100){totalCount nodes{
    id databaseId:fullDatabaseId author{login} authorAssociation body lastEditedAt
    viewerDidAuthor replyTo{id} state
  }}
}"""
COLLECT = """query($o:String!,$r:String!,$n:Int!,$endCursor:String){
 viewer{id} repository(owner:$o,name:$r){pullRequest(number:$n){
 ...Identity reviewDecision
 reviewThreads(first:100,after:$endCursor){totalCount pageInfo{hasNextPage endCursor}
   nodes{...Conversation isOutdated path line}}
 reviews(last:50){totalCount nodes{id author{login} authorAssociation state body lastEditedAt commit{oid}}}
 comments(last:100){totalCount nodes{id author{login} authorAssociation body lastEditedAt}}
}}}""" + FIELDS
READ = """query($id:ID!){viewer{id} node(id:$id){... on PullRequestReviewThread{
 ...Conversation pullRequest{...Identity}
}}}""" + FIELDS
REPLY = """mutation($id:ID!,$body:String!){
 addPullRequestReviewThreadReply(input:{pullRequestReviewThreadId:$id,body:$body}){comment{id}}}"""
RESOLVE = """mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{id isResolved}}}"""


def require(ok, message="incomplete GitHub response"):
    if not ok:
        sys.exit("ERROR " + message)


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()


def valid_id(value):
    # GitHub can return either padded base64 or the newer URL-safe IDs.
    return isinstance(value, str) and re.fullmatch(r"[a-zA-Z0-9_+/-]+={0,2}", value)


def graphql(query, **variables):
    # Pass reply text over stdin. gh needs field flags to handle the page cursor.
    args = ["gh", "api", "graphql"]
    payload = None
    if query == COLLECT:
        owner, name = repo.split("/")
        args += ["--paginate", "--slurp", "-f", "o=" + owner, "-f", "r=" + name,
                 "-F", f"n={pr}", "-f", "query=" + query]
    else:
        args += ["--input", "-"]
        payload = json.dumps(dict(query=query, variables=variables)).encode()
    result = subprocess.run(args, input=payload, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    try:
        pages = json.loads(result.stdout)
        if query != COLLECT:
            pages = [pages]
        if not result.returncode and pages and all(isinstance(p.get("data"), dict) and not p.get("errors")
                                                   for p in pages):
            return [p["data"] for p in pages] if query == COLLECT else pages[0]["data"]
    except (ValueError, AttributeError, TypeError):
        pass
    require(query in (REPLY, RESOLVE), "GitHub read failed or returned incomplete data")
    return {}  # A failed mutation may have reached GitHub. Read it back.


def mutation_result(data, field, node):
    payload = data.get(field)
    result = payload.get(node) if isinstance(payload, dict) else None
    return result if isinstance(result, dict) else {}


def identity(data, pull):
    require(pull["number"] == pr and pull["repository"]["nameWithOwner"].lower() == repo.lower()
            and valid_id(pull["id"]) and valid_id(data["viewer"]["id"])
            and re.fullmatch("[a-f0-9]{40}", pull["headRefOid"]), "PR identity mismatch")
    return [pull["id"], pull["headRefOid"], data["viewer"]["id"]]


def notes(connection):
    nodes = connection["nodes"]
    require(isinstance(nodes, list) and len({n["id"] for n in nodes}) == len(nodes))
    for n in nodes:
        require(valid_id(n["id"]) and isinstance(n["body"], str))
    return nodes


def note(n):
    return dict(id=n["id"], author=(n["author"] or {}).get("login"), association=n.get("authorAssociation"),
                body=n["body"], lastEditedAt=n["lastEditedAt"], digest=digest([n["body"], n["lastEditedAt"]]))


def collect():
    pages = graphql(COLLECT)
    first = pages[0]["repository"]["pullRequest"]
    key = identity(pages[0], first)
    threads, gaps, seen = [], [], set()
    for page in pages:
        pull = page["repository"]["pullRequest"]
        if identity(page, pull) != key:
            gaps.append("the head moved or the PR or viewer changed while reading threads")
        if any(pull[k] != first[k] for k in ("reviews", "comments", "reviewDecision", "state")):
            gaps.append("PR state, reviews or comments changed while paging")
        batch = pull["reviewThreads"]
        if batch["totalCount"] != first["reviewThreads"]["totalCount"]:
            gaps.append("thread count changed while paging")
        for thread in batch["nodes"]:
            tid = thread["id"]
            require(valid_id(tid) and tid not in seen and isinstance(thread["isResolved"], bool))
            seen.add(tid)
            if thread["isResolved"]:
                continue
            items = notes(thread["comments"])
            cut = not items or len(items) != thread["comments"]["totalCount"]
            if cut:
                gaps.append(f"thread {tid} has incomplete comments")
            threads.append(dict(id=tid, path=thread["path"], line=thread["line"], isOutdated=thread["isOutdated"],
                                comments=[dict(note(n), databaseId=n.get("databaseId")) for n in items],
                                truncated=cut, digest=digest([key, tid, items])))
    if batch["pageInfo"]["hasNextPage"] is not False or len(seen) != batch["totalCount"]:
        gaps.append("the thread list stopped before its last page or changed")
    for kind in ("reviews", "comments"):
        if len(notes(first[kind])) != first[kind]["totalCount"]:
            gaps.append(f"incomplete {kind}")
    if gaps:
        for thread in threads:
            thread["digest"] = None
    print(json.dumps(dict(headRefOid=key[1], reviewDecision=first["reviewDecision"], threads=threads,
                          reviews=[dict(note(n), state=n["state"], commit=(n["commit"] or {}).get("oid"))
                                   for n in first["reviews"]["nodes"] if n["body"]],
                          comments=[note(n) for n in first["comments"]["nodes"]],
                          complete=not gaps, truncated=gaps)))


def read(action):
    tid = action["threadId"]
    data = graphql(READ, id=tid)
    thread = data["node"]
    pull = thread["pullRequest"]
    key = identity(data, pull)
    require(pull["state"] == "OPEN" and key[1] == action["headRefOid"] and thread["id"] == tid,
            f"PR, head or thread changed for {tid}")
    items = notes(thread["comments"])
    resolved = thread["isResolved"]
    require(isinstance(resolved, bool) and items and len(items) == thread["comments"]["totalCount"])
    # The entire conversation must match the reviewed snapshot, with at most
    # one new reply. Never accept a root comment or an older same-text reply.
    if digest([key, tid, items]) == action["digest"]:
        require(len(items) < 100, f"cannot verify another reply within the first 100 comments on {tid}")
        require(not resolved and not any(n["viewerDidAuthor"] and n["body"] == action["body"] for n in items),
                f"{tid} already answered or resolved, check the original receipt")
        return None, False
    reply = items[-1]
    require(len(items) > 1 and digest([key, tid, items[:-1]]) == action["digest"]
            and reply["viewerDidAuthor"] is True and reply["body"] == action["body"]
            and reply["state"] == "SUBMITTED" and (reply["replyTo"] or {}).get("id") == items[0]["id"],
            f"changed thread or unverified reply on {tid}")
    return reply["id"], resolved


def save(path, receipt):
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as temp:
        json.dump(receipt, temp)
    Path(temp.name).replace(path)


def respond(action, directory):
    tid = action["threadId"]
    path = directory / (".receipt-" + digest([repo.lower(), pr, tid]))
    record = dict(head=action["headRefOid"], thread=tid, digest=action["digest"], reply=digest(action["body"]))
    reply_id, resolved = read(action)
    if path.exists():
        saved = json.loads(path.read_text())
        require(all(saved[k] == v for k, v in record.items()) and reply_id
                and saved["id"] in (None, reply_id) and (not saved["resolved"] or resolved),
                f"unconfirmed or changed receipt on {tid}, reconcile before retrying")
    elif not reply_id:
        # Claim before posting. A crash or uncertain write cannot cause a repost.
        with path.open("x") as pending:
            json.dump(dict(record, id=None, resolved=False), pending)
        result = graphql(REPLY, id=tid, body=action["body"])
        returned = mutation_result(result, "addPullRequestReviewThreadReply", "comment").get("id")
        if valid_id(returned):
            save(path, dict(record, id=returned, resolved=False))
        reply_id, resolved = read(action)
        require(reply_id and reply_id == returned, f"unconfirmed reply on {tid}, check before retrying")
    save(path, dict(record, id=reply_id, resolved=resolved))
    print("REPLIED", tid, reply_id, flush=True)
    if action.get("resolve") and not resolved:
        result = graphql(RESOLVE, id=tid)
        returned = mutation_result(result, "resolveReviewThread", "thread")
        if returned.get("id") != tid or returned.get("isResolved") is not True:
            read(action)
            sys.exit(f"ERROR unconfirmed resolution on {tid}, retry with the same actions")
        save(path, dict(record, id=reply_id, resolved=True))
        resolved = True
    if resolved:
        print("RESOLVED", tid)


def respond_all(path):
    actions = json.loads(path.read_text())
    require(isinstance(actions, list) and actions, "expected a nonempty array of actions")
    seen = set()
    for a in actions:
        require(valid_id(a["threadId"]) and a["threadId"] not in seen
                and a["headRefOid"] == actions[0]["headRefOid"]
                and re.fullmatch("[a-f0-9]{40}", a["headRefOid"]) and re.fullmatch("[a-f0-9]{64}", a["digest"])
                and isinstance(a["body"], str) and a["body"].strip() and isinstance(a.get("resolve", False), bool),
                "invalid or duplicate action")
        seen.add(a["threadId"])
    for action in actions:
        respond(action, path.parent)


cmd, repo, number, filename = sys.argv[1:]
pr = int(number)
try:
    if cmd == "collect":
        collect()
    elif cmd == "respond":
        respond_all(Path(filename))
    else:
        sys.exit("ERROR use pr-threads.sh collect or respond")
except (OSError, KeyError, TypeError, AttributeError, ValueError):
    sys.exit("ERROR invalid input, incomplete GitHub data or unreadable receipt")
