"""The numbers as a table for the job's summary, beside nova2's last ones."""
import io
import json
import os
import urllib.request
import zipfile

from limits import LIMITS


def before():
    """What the last full run of nova2 (ci.yml) measured, from its artifact; none where there is none to be had."""
    def get(url):
        request = urllib.request.Request(url)
        # Not for where GitHub sends on to: the artifacts' host refuses what it did not ask for.
        request.add_unredirected_header("Authorization", f"Bearer {os.environ['GITHUB_TOKEN']}")
        return urllib.request.urlopen(request, timeout=20).read()

    try:
        api = f"{os.environ['GITHUB_API_URL']}/repos/{os.environ['GITHUB_REPOSITORY']}/actions"
        runs = json.loads(get(f"{api}/workflows/perf.yml/runs?branch=nova2-check&status=completed&per_page=30"))["workflow_runs"]
        for run in (run for run in runs if run["conclusion"] != "cancelled"):
            for artifact in json.loads(get(f"{api}/runs/{run['id']}/artifacts"))["artifacts"]:
                if artifact["name"] == "perf" and str(run["id"]) != os.environ.get("GITHUB_RUN_ID"):
                    return json.loads(zipfile.ZipFile(io.BytesIO(get(artifact["archive_download_url"]))).read("results.json"))
    except (KeyError, OSError, ValueError, zipfile.BadZipFile) as error:
        print(f"nothing to compare with: {error}")
    return None


def table(head, rows):
    lines = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    return "\n".join(lines + ["| " + " | ".join(str(cell) for cell in row) + " |" for row in rows]) + "\n"


def number(value):
    return "" if value is None else f"{value:.0f}" if abs(value) >= 100 or value == int(value) else f"{value:.1f}"


def write(found, file):
    """Writes the summary, and gives a line for each number over its limit."""
    last, over, rows = before(), [], []
    for what, unit, most, why, take in LIMITS:
        now = take(found)
        try:
            then = take(last) if last else None
        except (KeyError, ValueError):
            then = None
        if now > most:
            over.append(f"{what}: {number(now)} {unit}, over {most}")
        rows.append([("❌ " if now > most else "") + what, f"**{number(now)}** {unit}", number(then), f"{most}", why])
    parts = ["# How fast and how quiet\n", table(["", "now", "nova2's last", "at most", "why that much"], rows)]

    opens = found["hands"]["open"]
    parts += ["\n## From the key to the first frame, ms\n",
              table(["", "first", "again", "MB kept by 18 more"], [[name, *map(number, row.values())] for name, row in opens.items()])]

    parts.append("\n## Memory, MB\n")
    steps = found["hands"]["memory"]
    held = {}
    for step, processes in steps.items():
        for row in processes:
            slot = held.setdefault((row["process"], row["nova"]), {}).setdefault(step, [0, 0])
            slot[0] += row["mb"]
            slot[1] += row["drawing"]
    parts.append(table(["process", "Nova's", "after login", "all opened once", "after 200", "once given back", "and for drawing without a GPU"],
                       [[name, "yes" if nova else "", *(number(row.get(step, [0, 0])[0]) for step in steps), number(row.get("after", [0, 0])[1])]
                        for (name, nova), row in held.items() if max(slot[0] for slot in row.values()) >= 1]))

    for name, title in (("quiet", "Left alone"), ("night", "Locked and dark")):
        still = found[name]
        minutes = still["seconds"] / 60
        parts += [f"\n## {title}, {minutes:.0f} minutes\n",
                  table(["process", "Nova's", "thread", "woken by", "times a minute", "every, s"],
                        [[row["process"], "yes" if row["nova"] else "", row["thread"], row["by"], f"{row['times'] / minutes:.1f}",
                          "" if row["every"] is None else f"{row['every']:.2f}"] for row in still["wakes"][:40]]),
                  "\nPictures drawn, at second: " + (", ".join(f"{at:.0f}" for at in still["pictures"][:60]) or "none") + "\n",
                  "\nPrograms started: " + (", ".join(f"{row['file']} (by {row['by']}, at {row['at']:.0f} s)" for row in still["started"][:30]) or "none") + "\n",
                  "\nSeconds of processor: " + (", ".join(f"{who} {spent}" for who, spent in still["processor"].items()) or "none") + "\n",
                  "\nFile events read: " + (", ".join(f"{who} {times}" for who, times in still["file events"].items()) or "none") + "\n",
                  "\nD-Bus: " + (", ".join(f"{row['from']} {row['message']} ×{row['times']} ({row['bus']})" for row in still["messages"][:30]) or "nothing") + "\n"]
    parts.append("\nLooked for every four seconds, as they are not there: "
                 + (", ".join(f"{path} ({who})" for who, path in found["quiet"]["missed"]) or "nothing") + "\n")
    file.write_text("\n".join(parts))
    return over
