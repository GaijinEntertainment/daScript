.. _tutorial_dasHV_https_wss:

=================================
HV-08 — HTTPS and WSS (TLS)
=================================

.. index::
    single: Tutorial; HTTPS
    single: Tutorial; TLS
    single: Tutorial; WSS
    single: Tutorial; init_wss
    single: Tutorial; dasHV

This tutorial covers serving over TLS. A server created with ``init_wss``
listens on both a plain HTTP port and an HTTPS port, using a certificate and
private key on disk. The same route handlers serve both.

Prerequisites: :ref:`tutorial_dasHV_http_server`.

Starting a TLS Server
=====================

Where a plain server calls ``init(port)``, a TLS server calls
``init_wss(port, httpsPort)``. The server then accepts plain HTTP on ``port``
and TLS on ``httpsPort``; the route API is unchanged:

.. code-block:: das

   class TutorialTlsServer : HvWebServer {
       def override onInit {
           GET("/secure") <| @(var req : HttpRequest?; var resp : HttpResponse?) : http_status {
               return resp |> TEXT_PLAIN("secure hello over TLS")
           }
       }
   }

   var server = new TutorialTlsServer()
   server->init_wss(18091, 18443)   // HTTP on 18091, HTTPS on 18443
   server->start()

The Certificate
===============

``init_wss`` takes an optional third argument — the directory holding
``server.crt`` and ``server.key``. When omitted it defaults to
``modules/dasHV/cert``, a self-signed pair that ships with dasHV:

.. code-block:: das

   server->init_wss(18091, 18443)                 // default cert dir
   server->init_wss(18091, 18443, "/path/certs")  // your own crt/key

TLS requires that dasHV was built with OpenSSL (the build enables it by
default, and ``-DDAS_HV_OPENSSL_DISABLED=ON`` turns it off). ``has_tls()``
answers whether it was; without it ``init_wss`` panics. If the certificate
files cannot be loaded, ``init_wss`` reports an error naming the expected
``server.crt`` / ``server.key`` paths.

The Client Checks the Certificate
=================================

A dasHV client checks who signed the certificate and which host it names. The
bundled one is self-signed and names no host, so the client refuses it and the
response is null. Check for null before reading a response:

.. code-block:: das

   GET("https://127.0.0.1:18443/secure") $(resp) {
       if (resp == null) {
           print("no response, the certificate is not trusted\n")
       }
   }

Using Your Own Certificate
==========================

Make a certificate that names the host you connect to, in a directory of its
own:

.. code-block:: bash

   mkdir my_cert
   openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=localhost" \
       -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" \
       -keyout my_cert/server.key -out my_cert/server.crt

Start the server with that directory. ``request_checked`` takes the file of
certificates to trust for one call, and returns ``0`` when the server proved
its name and the response arrived:

.. code-block:: das

   with_http_request() $(var request) {
       request.url := "https://127.0.0.1:18443/secure"
       request.timeout = 5
       let error = request_checked(request, "my_cert/server.crt", 4096) $(resp) {
           print("{resp.status_code}: {resp.body}\n")
       }
       assert(error == 0)
   }

Run the tutorial with the directory to see this request succeed:

.. code-block:: bash

   daslang.exe tutorials/dasHV/08_https_wss.das -- my_cert

The same threaded server-lifecycle helper from :ref:`tutorial_dasHV_http_server`
works unchanged — only ``init`` becomes ``init_wss`` and the client URL becomes
``https://``.

.. note::

   ``init_wss`` also enables secure WebSockets (``wss://``) on the TLS port for
   any WebSocket routes the server registers (see :ref:`tutorial_dasHV_websockets`).

.. seealso::

   Full source: :download:`tutorials/dasHV/08_https_wss.das <../../../../tutorials/dasHV/08_https_wss.das>`

   Previous tutorial: :ref:`tutorial_dasHV_sse_and_streaming`
