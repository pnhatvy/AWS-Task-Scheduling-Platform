const http = require("node:http");
const { randomUUID } = require("node:crypto");
const jobs = [];
const pageSize = 2;

http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "http://localhost:5174");
  res.setHeader("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
  res.setHeader("Access-Control-Allow-Headers", "Content-Type");
  function send(status, body) { res.writeHead(status, { "Content-Type": "application/json" }); res.end(JSON.stringify(body)); }
  if (req.method === "OPTIONS") { res.writeHead(204); res.end(); return; }
  const url = new URL(req.url, "http://localhost");
  if (url.pathname === "/api/v1/jobs" && req.method === "GET") {
    const offset = Number(url.searchParams.get("cursor") || 0);
    return send(200, { success: true, data: { items: jobs.slice(offset, offset + pageSize), nextCursor: offset + pageSize < jobs.length ? String(offset + pageSize) : null } });
  }
  if (url.pathname === "/api/v1/jobs" && req.method === "POST") {
    let body = "";
    req.on("data", chunk => { body += chunk; });
    req.on("end", () => {
      try {
        const job = { ...JSON.parse(body), jobId: randomUUID(), version: 1, status: "ACTIVE", scheduleState: "DISABLED" };
        jobs.unshift(job);
        send(201, { success: true, data: job });
      } catch { send(400, { success: false, error: { message: "Invalid JSON" } }); }
    });
    return;
  }
  const match = url.pathname.match(/^\/api\/v1\/jobs\/([^/]+)\/executions$/);
  if (match && req.method === "GET") {
    const job = jobs.find(item => item.jobId === decodeURIComponent(match[1]));
    if (!job) return send(404, { success: false, error: { message: "Job not found" } });
    return send(200, { success: true, data: { items: [], nextCursor: null } });
  }
  send(404, { success: false, error: { message: "Route not found" } });
}).listen(3001, "127.0.0.1", () => console.log("Mock API listening at http://127.0.0.1:3001 (data is temporary)"));
