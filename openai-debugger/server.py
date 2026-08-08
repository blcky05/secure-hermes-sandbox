import json
from http.server import BaseHTTPRequestHandler, HTTPServer

class RequestDumper(BaseHTTPRequestHandler):
    def log_request(self, code='-', size='-'):
        # Suppress the default one-line logging to keep our custom output clean
        pass

    def dump_request(self):
        print(f"\n{'='*50}")
        print(f"[{self.command}] {self.path}")
        print(f"{'='*50}")
        
        # Print Headers
        print("HEADERS:")
        for key, value in self.headers.items():
            print(f"  {key}: {value}")
            
        # Print Body
        content_length = int(self.headers.get('Content-Length', 0))
        if content_length > 0:
            print("\nBODY:")
            body = self.rfile.read(content_length).decode('utf-8', errors='replace')
            try:
                # Attempt to pretty-print JSON payload
                parsed_body = json.loads(body)
                print(json.dumps(parsed_body, indent=4))
            except json.JSONDecodeError:
                # Fallback to raw text if it's not JSON
                print(body)
        else:
            print("\nBODY: <Empty>")
                
        print(f"{'='*50}\n")
        
        # Return a valid OpenAI-like dummy response to prevent the SDK from crashing
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.end_headers()
        
        dummy_response = {
            "id": "chatcmpl-debug123",
            "object": "chat.completion",
            "created": 1718173148,
            "model": "debug-model",
            "choices": [{
                "index": 0,
                "message": {
                    "role": "assistant",
                    "content": "This is a dummy response from the local debug server."
                },
                "logprobs": None,
                "finish_reason": "stop"
            }],
            "usage": {"prompt_tokens": 0, "completion_tokens": 0, "total_tokens": 0}
        }
        self.wfile.write(json.dumps(dummy_response).encode('utf-8'))

    # Route all HTTP methods to the dumper
    def do_GET(self): self.dump_request()
    def do_POST(self): self.dump_request()
    def do_PUT(self): self.dump_request()
    def do_PATCH(self): self.dump_request()
    def do_DELETE(self): self.dump_request()
    def do_OPTIONS(self): self.dump_request()

if __name__ == "__main__":
    PORT = 8080
    server = HTTPServer(('0.0.0.0', PORT), RequestDumper)
    print(f"Listening for OpenAI requests on http://0.0.0.0:{PORT}")
    print("Press Ctrl+C to stop.")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nShutting down server.")
        server.server_close()