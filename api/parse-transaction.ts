import { parseTransactionRequest } from '../services/parseTransactionServer.js';

interface ParseRequest {
  method?: string;
  headers: { authorization?: string };
  body?: unknown;
}

interface ParseResponse {
  status(code: number): { json(body: unknown): void };
}

export default async function handler(req: ParseRequest, res: ParseResponse) {
  const { status, body } = await parseTransactionRequest(
    req.method, req.headers.authorization, () => req.body, process.env.GEMINI_API_KEY,
  );
  res.status(status).json(body);
}
