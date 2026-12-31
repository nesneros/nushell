# Remaining quota and usage for AI providers.
#
#   quota cloudflare   Workers AI neurons used today vs the free 10,000/day
#   quota openrouter   free-model requests and key budget left
#   quota opencode     OpenCode Zen balance and this month's spend
#   quota tokenharbor  Token Harbor free-tier window and Pass allowance
#   quota              all of the above

use ./models.nu

# Stored credential record for an integration in opencode.db: `key` is the API
# token (`access` for OAuth logins), `metadata` holds provider extras (eg. the
# Cloudflare account id or the OpenCode Console server).
def credential [integration: string] {
    open ~/.local/share/opencode/opencode.db
    | get credential
    | where integration_id == $integration
    | get 0.value
    | from json
}

# Model ids the provider serves at zero cost.
def free-models [provider: string] {
    models $provider | where free | get id | sort
}

# Print the provider's free model ids, if it has any.
def show-free [provider: string] {
    let free = (free-models $provider)
    if ($free | is-not-empty) { print $"Free models: ($free | str join ', ')" }
}

# Workers AI neurons used today vs the 10,000/day free allocation.
export def "quota cloudflare" [] {
    let cred = (credential 'cloudflare-workers-ai')
    let account = $cred.metadata.accountId
    let day = (date now | date to-timezone UTC | format date "%Y-%m-%d")
    let query = 'query { viewer { accounts(filter: {accountTag: "' + $account + '"}) { aiInferenceAdaptiveGroups(limit: 100, filter: {datetime_geq: "' + $day + 'T00:00:00Z"}) { count sum { totalNeurons } } } } }'

    let res = (http post --headers { Authorization: $"Bearer ($cred.key)" } https://api.cloudflare.com/client/v4/graphql ({query: $query} | to json))

    if (($res | get -o errors) != null) {
        error make { msg: $"Cloudflare error: ($res.errors.0.message)" }
    }

    let rows = $res.data.viewer.accounts.0.aiInferenceAdaptiveGroups
    let used = if ($rows | is-empty) { 0 } else { $rows | get sum.totalNeurons | math sum }
    let requests = if ($rows | is-empty) { 0 } else { $rows | get count | math sum }
    let limit = 10000
    let left = ($limit - $used | math round --precision 0 | into int)

    print $"Neurons today: ($used | math round --precision 1)/($limit) used, ($left) left"
    print $"Requests today: ($requests), resets 00:00 UTC"
    show-free 'cloudflare-workers-ai'
}

# Free-model requests and key budget left.
export def "quota openrouter" [] {
    let key = (credential 'openrouter').key
    let data = (http get --headers { Authorization: $"Bearer ($key)" } https://openrouter.ai/api/v1/key).data
    let free = $data.free_model_daily_requests

    print $"Free requests: ($free.remaining)/($free.limit) left, UTC day"
    print $"Key budget: ($data.limit_remaining | math round --precision 4)/($data.limit) left"
    print $"Spent today: ($data.usage_daily | math round --precision 6)"
    show-free 'openrouter'
}

# OpenCode Zen balance and this month's spend. Console amounts are micro-cents
# (1 USD = 100,000,000).
export def "quota opencode" [] {
    let cred = (credential 'opencode')
    let headers = { Authorization: $"Bearer ($cred.access)", Accept: 'application/json', 'x-org-id': $cred.metadata.orgID }
    let base = $cred.metadata.server
    let month = (date now | date to-timezone UTC | format date "%Y-%m")

    let status = (http get --headers $headers $"($base)/api/billing/status")
    let usage = (http get --headers $headers $"($base)/api/usage/cost-by-day")

    let balance = (($status.balanceMicroCents | into float) / 100000000 | math round --precision 2)
    let rows = ($usage | where date =~ $month)
    let spent = if ($rows | is-empty) { 0 } else { (($rows | get totalCostMicroCents | into float | math sum) / 100000000 | math round --precision 2) }

    print $"Balance: ($balance) USD"
    print $"Spent this month: ($spent) USD"
    show-free 'opencode'
}

# Token Harbor free-tier window and Pass allowance. Read-only, free, and not
# counted against the rate limit.
export def "quota tokenharbor" [] {
    let key = (credential 'tokenharbor').key
    let a = (http get --headers { Authorization: $"Bearer ($key)" } https://tokenharbor.ai/api/cli/free-tier)

    let reset = ($a.reset_at | into datetime | format date "%Y-%m-%d %H:%M")
    print $"Free tier: ($a.used_pct)% used, ($a.req_used) requests, resets ($reset)"
    if $a.on_plan {
        print $"($a.plan_name): ($a.plan_used_pct)% of this week used"
    }
    print $"Free models: ($a.models | str join ', ')"
}

# All providers, one after the other.
export def main [] {
    print "\n=== Cloudflare ==="
    quota cloudflare
    print "\n=== OpenRouter ==="
    quota openrouter
    print "\n=== OpenCode ==="
    quota opencode
    print "\n=== Token Harbor ==="
    quota tokenharbor
}
