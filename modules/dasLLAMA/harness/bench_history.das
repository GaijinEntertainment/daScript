options gen2
options indenting = 4
options _dasllama_internal = true

// bench_history - what the bench tools measured on this box and the boxes whose cards it holds.
// Every run of lcpp_bench, model_bench_run and the server's /bench leaves a card under the
// history folder (DASLLAMA_BENCH_HISTORY, by default ~/.bench-history): <box>/<YYYY-MM>/<card>.
//
//   bin/daslang modules/dasLLAMA/harness/bench_history.das -- [word ...] [--last N]
//       the newest runs whose tool, box, model, engine, backend, flavor or note hold every word
//   ... -- [word ...] --diff
//       the newest such run against the run before it of the same tool, box, model, engine,
//       backend and flavor
//   ... -- [word ...] --note "<text>" [--card <path>]
//       sets the note of the newest such card, or of the card named; its rows are not touched
//   ... -- --new
//       the cards the history folder's git clone has not pushed
//   ... -- --push
//       commits every new or noted card and pushes it; the folder's own README says more

require _bench_history
require dasllama/dasllama_env
require daslib/clargs
require daslib/fio
require math

[CommandLineArgs]
struct HistoryArgs {
    @clarg_positional
    @clarg_doc = "Words a run's tool, box, model, engine, backend, flavor or note must all hold"
    words : array<string>

    @clarg_doc = "How many runs to list (default 10)"
    last : int = 10

    @clarg_doc = "Show the newest matching run against the run before it"
    diff : bool

    @clarg_doc = "Set this note on the newest matching card, or on --card"
    note : string

    @clarg_doc = "The card --note writes to, in place of the newest matching one"
    card : string

    @clarg_name = "new"
    @clarg_doc = "List the cards the history folder's git clone has not pushed"
    unpushed : bool

    @clarg_doc = "Commit the new and the noted cards and push them"
    push : bool
}

def private git_text(root : string; args : array<string>) : tuple<rc : int; text : string> {
    var argv <- ["git", "-c", "core.quotePath=false"]   //! a model name past ASCII is listed as it is on disk
    argv |> push_from(args)
    var output : string
    let no_env : array<string>
    let rc = run_and_capture(argv, root, no_env, output)
    delete argv
    return (rc = rc, text = output)
}

struct private CardListing {
    failed : string     //! git's own words where the listing did not run
    cards : array<string>
}

def private card_listing(root : string; args : array<string>; porcelain : bool) : CardListing {
    let ran = git_text(root, args)
    return <- CardListing(failed = ran.rc == 0 ? "" : "git exit {ran.rc}: {ran.text}",
        cards <- cards_listed(ran.rc == 0 ? ran.text : "", porcelain))
}

def private uncommitted_cards(root : string) : CardListing =>
    card_listing(root, ["status", "--porcelain", "-uall"], true)

//! the cards of the commits this clone holds and its remote's main does not
def private committed_cards(root : string) : CardListing =>
    card_listing(root, ["log", "--name-only", "--format=", "origin/main..HEAD"], false)

def private listing_failed(listing : CardListing) : bool {
    return false if (empty(listing.failed))
    print("bench_history: git did not list the cards - nothing is pushed:\n{listing.failed}\n")
    return true
}

def private first_note(path : string) : string {
    var of_card <- bench_card_entries(path, fread(path))
    let note = empty(of_card) ? "" : of_card[0].note
    delete of_card
    return note
}

//! "" where `cards` are committed, else git's own words
def private commit_cards(root : string; cards : array<string>) : string {
    var notes <- [for (card in cards); first_note(path_join(root, card))]
    let message = cards_commit_message(cards, notes)
    delete notes
    var staging <- cards_add_argv(cards)
    var committing <- cards_commit_argv(message, cards)
    let staged = git_text(root, staging)
    let committed = staged.rc == 0 ? git_text(root, committing) : staged
    delete staging
    delete committing
    return committed.rc == 0 ? "" : "git exit {committed.rc}: {committed.text}"
}

def private push_cards(root : string) : int {
    var fresh <- uncommitted_cards(root)
    let unlisted = listing_failed(fresh)
    let uncommitted = (unlisted || empty(fresh.cards)) ? "" : commit_cards(root, fresh.cards)
    delete fresh
    return 1 if (unlisted)
    if (!empty(uncommitted)) {
        print("bench_history: the cards are not committed:\n{uncommitted}\n")
        return 1
    }
    var waiting <- committed_cards(root)
    let unknown = listing_failed(waiting)
    let count = length(waiting.cards)
    delete waiting
    return 1 if (unknown)
    if (count == 0) {
        print("bench_history: nothing to push\n")
        return 0
    }
    //! --autostash: what else the folder holds, staged or not, is set aside for the rebase and put back
    let pulled = git_text(root, ["pull", "-q", "--rebase", "--autostash", "origin", "main"])
    let pushed = pulled.rc == 0 ? git_text(root, ["push", "-q", "origin", "HEAD:main"]) : pulled
    if (pushed.rc != 0) {
        print("bench_history: the push did not finish - the cards stay committed here:\n{pushed.text}\n")
        return 1
    }
    print("bench_history: pushed {count} card(s)\n")
    return 0
}

def private list_unpushed(root : string) : int {
    var fresh <- uncommitted_cards(root)
    var committed <- committed_cards(root)
    let unlisted = listing_failed(fresh) || listing_failed(committed)
    if (!unlisted) {
        for (card in committed.cards) {
            if (find_index(fresh.cards, card) < 0) {
                fresh.cards |> push(card)
            }
        }
        for (card in fresh.cards) {
            print("{card}\n")
        }
        print("{length(fresh.cards)} card(s) not pushed\n")
    }
    delete fresh
    delete committed
    return unlisted ? 1 : 0
}

def private set_note(path, note : string) : int {
    let text = bench_card_with_note(fread(path), note)
    if (empty(text) || !fwrite(path, text)) {
        print("bench_history: {path} is not a card, or it could not be written\n")
        return 1
    }
    print("noted: {path}\n")
    return 0
}

[export]
def main : int {
    var args = HistoryArgs()
    let parsed = parse_args_with_help(args, "bench_history")
    return parsed if (parsed >= 0)
    let root = bench_history_root()
    if (empty(root)) {
        print("bench_history: this box keeps no bench history - make ~/.bench-history, or clone the cards there\n")
        return 1
    }
    if ((args.push || args.unpushed) && !stat(path_join(root, ".git")).is_valid) {
        print("bench_history: {root} is not a git clone - its cards stay on this box\n")
        return 1
    }
    return push_cards(root) if (args.push)
    return list_unpushed(root) if (args.unpushed)
    return set_note(args.card, args.note) if (!empty(args.note) && !empty(args.card))
    var entries <- bench_history_entries(root)
    var shown <- [for (i in range(length(entries))); i; where card_entry_matches(entries[i], args.words)]
    if (empty(shown)) {
        print("bench_history: no run holds every word\n")
        return 1
    }
    var rc = 0
    if (!empty(args.note)) {
        rc = set_note(entries[shown[0]].path, args.note)
    } elif (args.diff) {
        let before = previous_card_entry(entries, shown[0])
        if (before < 0) {
            print("{card_entry_text(entries[shown[0]])}    the first run of its kind - nothing to compare\n")
        } else {
            print(card_diff_text(entries[shown[0]], entries[before]))
        }
    } else {
        for (i in range(min(args.last, length(shown)))) {
            print(card_entry_text(entries[shown[i]]))
        }
        print("{length(shown)} run(s) match\n")
    }
    delete entries
    delete shown
    return rc
}
