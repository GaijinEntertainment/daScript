#pragma once

#ifndef HV_STATICLIB
#define HV_STATICLIB
#endif

#ifdef _MSC_VER
#pragma warning(disable:4458)
#endif

#include <hv/requests.h>
#include <hv/HttpServer.h>
#include <hv/WebSocketClient.h>
#include <hv/WebSocketServer.h>

#include "daScript/simulate/simulate.h"
#include "daScript/misc/handle_registry.h"

namespace das {
    struct WebSocketAdmission;

    // websocket client
    Handle<hv::WebSocketClient> makeWebSocketClient ( const void * pClass, const StructInfo * info, Context * context );
    int das_wsc_open ( Handle<hv::WebSocketClient> h, const char* url );
    int das_wsc_send ( Handle<hv::WebSocketClient> h, const char* msg );
    int das_wsc_send_buf ( Handle<hv::WebSocketClient> h, const char* msg, int32_t len, ws_opcode opcode );
    int das_wsc_close ( Handle<hv::WebSocketClient> h );
    void das_hv_set_log_file ( const char * path );
    bool das_hv_has_tls ();
    bool das_wsc_is_connected ( Handle<hv::WebSocketClient> h );
    void das_wsc_tick ( Handle<hv::WebSocketClient> h );

    // websocket server
    Handle<hv::WebSocketServer> makeWebSocketServer ( int port, int httpsPort, const char * pathToCert, const void * pClass, const StructInfo * info, Context * context, LineInfoArg * at );
    int das_wss_send ( Handle<hv::WebSocketChannel> h, const char * msg, ws_opcode opcode, bool fin );
    int das_wss_send_buf ( Handle<hv::WebSocketChannel> h, const char * buf, int32_t len, ws_opcode opcode, bool fin );
    int das_wss_send_fragment ( Handle<hv::WebSocketChannel> h, const char * buf, int32_t len, int32_t fragment, ws_opcode opcode );
    int das_wss_close_channel ( Handle<hv::WebSocketChannel> h );
    bool das_wss_set_bind_host ( Handle<hv::WebSocketServer> h, const char * host );
    bool das_wss_upgrade(Handle<hv::WebSocketServer> h, int timeout_ms, Lambda lmb, Context * context, LineInfoArg * at);
    int das_accept_websocket(Handle<WebSocketAdmission> admission, const char * protocol);
    int das_reject_websocket(Handle<WebSocketAdmission> admission, int status);
    bool das_wss_set_access_log(Handle<hv::WebSocketServer> h, bool enabled);
    bool das_wss_set_limits(Handle<hv::WebSocketServer> h, int http_bytes, int ws_bytes, int events, int queue_bytes);
    int das_wss_start ( Handle<hv::WebSocketServer> h );
    int das_wss_bound_port ( Handle<hv::WebSocketServer> h );
    int das_wss_bound_https_port ( Handle<hv::WebSocketServer> h );
    void das_wss_tick ( Handle<hv::WebSocketServer> h );
    int das_wss_stop ( Handle<hv::WebSocketServer> h );

    // server routes
    void das_wss_get ( Handle<hv::WebSocketServer> h, const char * url, Lambda lmb, Context * context, LineInfoArg * at );
    void das_wss_post ( Handle<hv::WebSocketServer> h, const char * url, Lambda lmb, Context * context, LineInfoArg * at );
    void das_wss_put ( Handle<hv::WebSocketServer> h, const char * url, Lambda lmb, Context * context, LineInfoArg * at );
    void das_wss_del ( Handle<hv::WebSocketServer> h, const char * url, Lambda lmb, Context * context, LineInfoArg * at );
    void das_wss_patch ( Handle<hv::WebSocketServer> h, const char * url, Lambda lmb, Context * context, LineInfoArg * at );
    void das_wss_head ( Handle<hv::WebSocketServer> h, const char * url, Lambda lmb, Context * context, LineInfoArg * at );
    void das_wss_any ( Handle<hv::WebSocketServer> h, const char * url, Lambda lmb, Context * context, LineInfoArg * at );
    void das_wss_sse ( Handle<hv::WebSocketServer> h, const char * url, Lambda lmb, Context * context, LineInfoArg * at );
    void das_wss_stream ( Handle<hv::WebSocketServer> h, const char * url, Lambda lmb, Context * context, LineInfoArg * at );
    void das_wss_static ( Handle<hv::WebSocketServer> h, const char * path, const char * dir );
    void das_wss_allow_cors ( Handle<hv::WebSocketServer> h );
    bool das_wss_set_connection_limits ( Handle<hv::WebSocketServer> h, int messages, int bytes, int write_bytes );
    void das_wss_set_document_root ( Handle<hv::WebSocketServer> h, const char * dir );
    void das_wss_set_home_page ( Handle<hv::WebSocketServer> h, const char * filename );
    void das_wss_set_index_of ( Handle<hv::WebSocketServer> h, const char * dir );
    void das_wss_set_error_page ( Handle<hv::WebSocketServer> h, const char * filename );

    // response writer (streaming / SSE) — handle-first so they marshal onto the server loop
    int das_writer_respond ( Handle<hv::WebSocketServer> h, hv::HttpResponseWriter * w, int32_t status, const char * content_type, const char * body );
    int das_writer_set_header ( Handle<hv::WebSocketServer> h, hv::HttpResponseWriter * w, const char * key, const char * value );
    int das_writer_serve_file ( Handle<hv::WebSocketServer> h, hv::HttpResponseWriter * w, const char * filepath );
    int das_writer_end_headers ( Handle<hv::WebSocketServer> h, hv::HttpResponseWriter * w, const char * key, const char * value );
    int das_writer_sse_event ( Handle<hv::WebSocketServer> h, hv::HttpResponseWriter * w, const char * data, const char * event );
    int das_writer_write_chunked ( Handle<hv::WebSocketServer> h, hv::HttpResponseWriter * w, const char * data );
    void das_writer_set_keepalive_timeout ( Handle<hv::WebSocketServer> h, hv::HttpResponseWriter * w, int32_t timeout_ms );
    int das_writer_serve_file_stream(Handle<hv::WebSocketServer> h, hv::HttpResponseWriter * w, const char * filepath, int64_t max_bytes);
    void das_writer_close ( Handle<hv::WebSocketServer> h, hv::HttpResponseWriter * w );
    void das_writer_release ( Handle<hv::WebSocketServer> h, hv::HttpResponseWriter * w );
    bool das_writer_is_connected ( Handle<hv::WebSocketServer> h, hv::HttpResponseWriter * w );
    int32_t das_closed_writer_count ( Handle<hv::WebSocketServer> h );

    // response helpers
    http_status das_resp_string ( HttpResponse * resp, const char * msg, http_status status );
    http_status das_resp_json ( HttpResponse * resp, const char * json_str, http_status status );
    http_status das_resp_redirect ( HttpResponse * resp, const char * location, http_status status );
    http_status das_resp_file ( HttpResponse * resp, const char * filepath );
    http_status das_resp_data ( HttpResponse * resp, const char * data, int32_t len, http_status status );
    void das_resp_set_header ( HttpResponse * resp, const char * key, const char * value );
    void das_resp_set_content_type ( HttpResponse * resp, const char * ct );
    int das_http_response_content_length ( const HttpResponse & resp );

    // request parameter access
    void das_httpr_each_param ( HttpRequest * req, const TBlock<void,const char *,const char *> & block, Context * context, LineInfoArg * at );
    void das_httpr_set_header ( HttpRequest * req, const char * key, const char * value );
    char * das_httpm_get_header ( HttpMessage * msg, const char * key, Context * context, LineInfoArg * at );
    void das_httpm_each_header ( HttpMessage * msg, const TBlock<void,const char *,const char *> & block, Context * context, LineInfoArg * at );
    char * das_httpr_status_message ( HttpResponse * resp, Context * context, LineInfoArg * at );
    char * das_httpr_get_param ( HttpRequest * req, const char * key, Context * context, LineInfoArg * at );
    char * das_httpr_client_ip ( HttpRequest * req, Context * context, LineInfoArg * at );

    // request configuration
    void das_httpr_set_basic_auth ( HttpRequest * req, const char * username, const char * password );
    void das_httpr_set_bearer_token_auth ( HttpRequest * req, const char * token );
    void das_httpr_set_timeout ( HttpRequest * req, int sec );
    void das_httpr_set_connect_timeout ( HttpRequest * req, int sec );
    void das_httpr_allow_redirect ( HttpRequest * req, bool on );
    void das_httpr_set_param ( HttpRequest * req, const char * key, const char * value );
    void das_httpr_set_content_type ( HttpRequest * req, const char * ct );

    // HTTP verbs
    void das_req_GET ( const char * url, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_GET_H ( const char * url, const TTable<char *,char *> & tab, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_POST ( const char * url, const char * text, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_POST_H ( const char * url, const char * text, const TTable<char *,char *> & tab, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_POST_HF ( const char * url, const char * text, const TTable<char *,char *> & tab, const TTable<char *,char *> & from, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_PUT ( const char * url, const char * text, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_PUT_H ( const char * url, const char * text, const TTable<char *,char *> & tab, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_PUT_HF ( const char * url, const char * text, const TTable<char *,char *> & tab, const TTable<char *,char *> & from, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_PATCH ( const char * url, const char * text, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_PATCH_H ( const char * url, const char * text, const TTable<char *,char *> & tab, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_PATCH_HF ( const char * url, const char * text, const TTable<char *,char *> & tab, const TTable<char *,char *> & from, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_DELETE ( const char * url, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_DELETE_H ( const char * url, const TTable<char *,char *> & tab, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_HEAD ( const char * url, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_HEAD_H ( const char * url, const TTable<char *,char *> & tab, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    int das_req_REQUEST_CHECKED(HttpRequest * req, const char * ca_file, int max_response_bytes,
        const TBlock<void,TTemporary<HttpResponse*>> & block, Context * context, LineInfoArg * at);
    void das_req_REQUEST ( HttpRequest * req, const TBlock<void,HttpResponse*> & block, Context * context, LineInfoArg * at );
    void das_req_REQUEST_CB ( HttpRequest * req, const TBlock<void,const uint8_t*,int32_t> & on_body, const TBlock<void,HttpResponse*> & on_complete, Context * context, LineInfoArg * at );
    void das_req_REQUEST_CB_S ( HttpRequest * req, const TBlock<void,const char*> & on_body, const TBlock<void,HttpResponse*> & on_complete, Context * context, LineInfoArg * at );

    // cookies
    void das_httpreq_add_cookie ( HttpRequest * req, const char * name, const char * value );
    void das_httpreq_add_cookie_ex ( HttpRequest * req, const char * name, const char * value, const char * domain, const char * path, int max_age, bool secure, bool httponly );
    char * das_httpreq_get_cookie ( HttpRequest * req, const char * name, Context * context, LineInfoArg * at );
    void das_httpreq_each_cookie ( HttpRequest * req, const TBlock<void,const char *,const char *> & block, Context * context, LineInfoArg * at );
    void das_httpresp_add_cookie ( HttpResponse * resp, const char * name, const char * value );
    void das_httpresp_add_cookie_ex ( HttpResponse * resp, const char * name, const char * value, const char * domain, const char * path, int max_age, bool secure, bool httponly );
    char * das_httpresp_get_cookie ( HttpResponse * resp, const char * name, Context * context, LineInfoArg * at );
    void das_httpresp_each_cookie ( HttpResponse * resp, const TBlock<void,const char *,const char *> & block, Context * context, LineInfoArg * at );

    // form data
    void das_httpr_set_form_data ( HttpRequest * req, const char * name, const char * value );
    void das_httpr_set_form_file ( HttpRequest * req, const char * name, const char * filepath );
    char * das_httpreq_get_form_data ( HttpRequest * req, const char * name, Context * context, LineInfoArg * at );
    int das_httpreq_save_form_file ( HttpRequest * req, const char * name, const char * path );
    void das_httpreq_each_form_field ( HttpRequest * req, const TBlock<void,const char *,const char *,const char *> & block, Context * context, LineInfoArg * at );

    // url-encoded
    void das_httpr_set_url_encoded ( HttpRequest * req, const char * key, const char * value );
    char * das_httpreq_get_url_encoded ( HttpRequest * req, const char * key, Context * context, LineInfoArg * at );
}
