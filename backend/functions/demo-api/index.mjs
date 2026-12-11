export const handler = async (event) => {
  const method = event.requestContext?.http?.method;
  const path = event.rawPath;

  console.log("Incoming request:", {
    method,
    path,
  });

  const response = (statusCode, data) => ({
    statusCode,
    headers: {
      "Content-Type": "application/json",
    },
    body: JSON.stringify(data),
  });

  // Successful endpoint
  if (method === "GET" && path === "/health") {
    return response(200, {
      success: true,
      message: "Demo API is running",
      timestamp: new Date().toISOString(),
    });
  }

  // Simulated server error
  if (method === "GET" && path === "/error") {
    return response(500, {
      success: false,
      message: "Simulated internal server error",
      timestamp: new Date().toISOString(),
    });
  }

  // Endpoint not found
  return response(404, {
    success: false,
    message: "Endpoint not found",
  });
};
