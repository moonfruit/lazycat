#!/usr/bin/env bash
set -euo pipefail

marker="<!-- release-failure:$KIND:$TARGET -->"
endpoint="repos/$GITHUB_REPOSITORY/issues"
# List directly: issue search can lag just after creating an incident.
open=$(gh api --paginate --slurp "$endpoint?state=open&per_page=100")
number=$(jq -er --arg marker "$marker" '
    [ .[][] | select(.pull_request == null and .user.login == "github-actions[bot]"
        and ((.body // "") | contains($marker))) | .number ] | first // 0
' <<< "$open")
if [[ $FAILED == true ]]; then
    if [[ $number != 0 ]]; then exit 0; fi
    run="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/attempts/$GITHUB_RUN_ATTEMPT"
    gh api --method POST "$endpoint" -f "title=[CI] $KIND/$TARGET 发布失败" \
        -f "body=$marker
目标 \`$KIND/$TARGET\` 发布失败。[查看工作流日志]($run)。

持续失败期间不会重复提醒，恢复后由 CI 自动关闭。" \
        -f "assignees[]=$GITHUB_REPOSITORY_OWNER" --jq '.html_url'
elif [[ $number != 0 ]]; then
    gh api --method PATCH "$endpoint/$number" -f state=closed -f state_reason=completed --jq '.html_url'
fi
