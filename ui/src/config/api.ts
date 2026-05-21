import axios from "axios";

// Relative path: nginx proxies /api → Rust API on port 8080, same host.
// Standalone dev without nginx: change to "http://localhost:8080/api"
export const API_BASE_URL = "/api";

export const createApiClient = (baseURL: string = API_BASE_URL) => {
  return axios.create({
    baseURL,
  });
};
