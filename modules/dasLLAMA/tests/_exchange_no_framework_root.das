options gen2
options _dasllama_internal = true

require dasllama/dasllama_exchange
require daslib/fio

// test_exchange_without_the_tune_framework runs this with dasLLVM left out of the compile: the exchange
// module's calls into the tune framework take their no-framework arms, and with no sidecar path nothing is written.

[export]
def main {
    let policy = exchange_policy_from_config("")
    print("STATUS {exchange_status_json(policy)}\n")
    exchange_register_resolver("no_such_app.json")
    print("REGISTERED\n")
    let consent = exchange_record_consent(true)
    print("CONSENT {consent} wrote={stat(".consent").is_valid}\n")
    let retune = exchange_request_retune()
    print("RETUNE refused={!empty(retune)} wrote={stat(".retune").is_valid}\n")
}
