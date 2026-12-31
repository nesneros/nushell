# Models from the models.dev catalog cached in opencode.db, one row per model.
#
#   models              every model
#   models openrouter   one provider only
export def main [provider?: string] {
    open ~/.local/share/opencode/opencode.db
    | get kv
    | where key == 'models-dev:v4:catalog'
    | get 0.value
    | from json
    | get body
    | from json
    | transpose provider entry
    | where {|r| $provider == null or $r.provider == $provider }
    | each {|r|
        let p = $r.entry
        $p.models
        | transpose id m
        | each {|row|
            let m = $row.m
            let c = ($m.cost?.text? | default {})
            let inp = ($c.input?.price?)
            let out = ($c.output?.price?)
            {
                provider: $p.id
                id: $row.id
                name: $m.name
                free: (($inp == 0) and ($out == 0))
                context: ($m.limit?.context?)
                max_output: ($m.limit?.output?)
                input_usd: $inp
                output_usd: $out
                tools: ($m.capabilities?.tools?.supported?)
                reasoning: ($m.capabilities?.reasoning?.supported?)
                open_weights: ($m.open_weights?)
                release_date: ($m.release_date?)
            }
        }
    }
    | flatten
}
