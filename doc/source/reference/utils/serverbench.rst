.. _utils_serverbench:

.. index::
   single: Utils; serverbench
   single: Utils; Benchmarks

=====================================================
 serverbench --- Benches That Read a Chat Server
=====================================================

The programs under ``utils/serverbench/`` measure a chat server through its
own ports: a bench is a client, and it times every turn itself.  Each is a
client of any OpenAI-compatible
server - dasllama-server, or another server on the same model.  The three
benches load no engine module; the runner loads the engine's bench rig for
the card it writes.

Quick start
===========

Start a server, then point a bench at it::

   daslang utils/serverbench/model_bench.das -- --url http://127.0.0.1:8080

``model_bench.das`` reads a model's own prefill and decode rates: up a ladder
of prompt lengths, with several streams at once, with speculative decoding
on, after a long context, and for a question about a picture.
``served_bench.das`` reads what one client waits for - the time to the first
token cold and warm, and the decode rate - and with its speech and image
flags the same for a transcription, a synthesis and a question about an
image.  ``load_bench.das`` reads how much a server gets through under a
standing load of coding agents.  ``model_bench_run.das`` is the model bench's
runner: for each model of ``model_bench.json`` it starts a server, runs the
bench against it, stops it, and writes what the run measured, and with
``--load`` the load bench's totals beside it.

``dasllama-cli server-bench`` is the same model bench as a command of the
server's download, for a box with no daslang.

``README.md`` beside them names each program's flags and says what each row
means.

.. seealso::

   :ref:`utils_dasllama_server` -- the server these benches read
