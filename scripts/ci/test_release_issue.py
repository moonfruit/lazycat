import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("release-issue.sh")


class ReleaseIssueTest(unittest.TestCase):
    def test_incident_lifecycle(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            gh = root / "gh"
            gh.write_text("""#!/usr/bin/env bash
set -eu
if [[ $2 == --paginate ]]; then
    cat "$STATE"
else
    printf '%s\\n' "$@" >> "$WRITES"
fi
""")
            gh.chmod(0o755)
            state = root / "issues.json"
            writes = root / "writes"
            env = dict(os.environ, PATH=f"{root}:{os.environ['PATH']}", STATE=str(state),
                       WRITES=str(writes), KIND="lpk", TARGET="myip", GITHUB_REPOSITORY="owner/repo",
                       GITHUB_REPOSITORY_OWNER="owner", GITHUB_RUN_ID="42", GITHUB_RUN_ATTEMPT="2",
                       GITHUB_SERVER_URL="https://github.com")

            def reconcile(failed, issues):
                writes.write_text("")
                state.write_text(json.dumps([[], issues]))
                subprocess.run(["bash", SCRIPT], env=dict(env, FAILED=failed), check=True)
                return writes.read_text()

            issue = dict(number=7, user={"login": "github-actions[bot]"},
                         body="<!-- release-failure:lpk:myip -->")
            others = [dict(issue, user={"login": "someone"}),
                      dict(issue, body="<!-- release-failure:image:myip -->")]
            created = reconcile("true", others)
            self.assertIn("POST\n", created)
            self.assertIn("assignees[]=owner", created)
            self.assertIn("/runs/42/attempts/2", created)
            self.assertEqual(reconcile("true", [*others, issue]), "")
            self.assertIn("repos/owner/repo/issues/7\n", reconcile("false", [*others, issue]))
            self.assertEqual(reconcile("false", others), "")
