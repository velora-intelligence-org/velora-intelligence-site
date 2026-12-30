import tls from "node:tls";
import fs from "node:fs";
const key = fs.readFileSync(process.env.TLS_KEY);
const cert = fs.readFileSync(process.env.TLS_CERT);
const server = tls.createServer({ key, cert, SNICallback(_servername, cb) {
  // Always present the source.example.com certificate. The client must reject it
  // when it verifies a different requested hostname.
  cb(null, undefined);
}}, (socket) => {
  let request = "";
  socket.on("data", (chunk) => {
    request += chunk.toString("latin1");
    if (!request.includes("\r\n\r\n")) return;
    if (!request.startsWith("GET /probe HTTP/1.1\r\n") || !request.includes("Host: source.example.com\r\n")) {
      socket.end("HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n");
      return;
    }
    const body = "edge-runtime-tcp-tls-ok";
    socket.end("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: " + Buffer.byteLength(body) + "\r\n\r\n" + body);
  });
});
server.listen(Number(process.env.TLS_PORT), "127.0.0.1", () => process.stdout.write("TLS_PROBE_READY\n"));
