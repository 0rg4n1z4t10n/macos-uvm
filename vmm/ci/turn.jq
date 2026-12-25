# Input: all jobs of the unfinished runs. Output: "go" or "wait", and why. See turn.sh.
def at: if . then fromdateiso8601 else now end;
($order | split(" ")) as $order
| [.[] | select(.name | test("Mac turn "))] as $turns
| [.[] | select(.labels | map(startswith("macos")) | any) | . + {session: "\(.run_id) \(.name | sub(" \\(ask \\d+\\)$"; ""))"}]
# A run has two Macs at most: the rest of a longer list of jobs is held back by max-parallel, but reads as queued.
| (group_by(.session) | map(select(any(.status == "in_progress") or all(.status == "queued")) | .[0]) | group_by(.run_id) | map([length, 2] | min) | add // 0) as $macs
| ([.[] | select((.labels | map(startswith("macos")) | any) and (.status == "queued" or .started_at != null) and .conclusion != "skipped") | .run_id] | unique) as $known
| ([$turns[] | select(.conclusion == "success" and (now - (.completed_at | at)) < 180 and (.run_id as $r | $known | index($r) | not)) | .run_id] | unique) as $leaving
| [$turns[] | select(.status != "completed")
    | {run: "\(.run_id)", stream: (.name | sub(".*Mac turn "; "")), since: ((.started_at // .created_at) | at)}
    | . + {old: ((now - .since) >= $age * 60)}] as $waiting
| ($waiting | sort_by(if .old then [0, .since, .run] else [1, (.stream as $s | $order | index($s) // 99), .since, .run] end)) as $line
| (([$line[] | (.run == $run and .stream == $stream)] | index(true)) // 0) as $place
| ($line_max - $macs - ($leaving | length)) as $free
| "\(if $place < $free then "go" else "wait" end): \($macs) sessions run or wait at GitHub, \($leaving | length) on their way, place \($place + 1) of \($line | length) here (\([$line[].stream] | join(", ")))"
