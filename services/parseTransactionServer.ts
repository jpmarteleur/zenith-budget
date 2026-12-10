import { GoogleGenAI, Type } from '@google/genai';
import { createClient } from '@supabase/supabase-js';
import { CATEGORY_NAMES } from '../types.js';
import { decodeParsedTransaction } from '../utils/transactions.js';
import { supabaseAnonKey, supabaseUrl } from './supabaseProject.js';

const supabase = createClient(supabaseUrl, supabaseAnonKey, {
  auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
});

const schema = {
  type: Type.OBJECT,
  properties: {
    amount: { type: Type.NUMBER, description: 'The transaction amount as a positive number.' },
    category: { type: Type.STRING, enum: [...CATEGORY_NAMES] },
    subcategory: { type: Type.STRING, description: 'A concise subcategory. Reuse an existing one if suitable.' },
    note: { type: Type.STRING, description: 'Additional details or the original merchant name.' },
  },
  required: ['amount', 'category', 'subcategory', 'note'],
};

const errorResponse = (status: number, error: string) => ({ status, body: { error } });
const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value);

export class RequestBodyTooLargeError extends Error {}

export async function parseTransactionRequest(
  method: string | undefined,
  authorization: string | undefined,
  readBody: () => unknown | Promise<unknown>,
  apiKey: string | undefined,
) {
  if (method !== 'POST') return errorResponse(405, 'Method not allowed');

  const token = authorization?.match(/^Bearer ([^\s,]+)$/i)?.[1];
  if (!token) return errorResponse(401, 'A Supabase session is required.');

  // Supabase Auth verifies the supplied access token with the same project the clients use.
  try {
    const { data, error } = await supabase.auth.getUser(token);
    if (error && ![400, 401, 403].includes(error.status ?? 0)) {
      return errorResponse(503, 'Could not verify the session.');
    }
    if (error || !data.user) return errorResponse(401, 'Invalid or expired session.');
  } catch {
    return errorResponse(503, 'Could not verify the session.');
  }

  let body: unknown;
  try {
    body = await readBody();
  } catch (error) {
    if (error instanceof RequestBodyTooLargeError) {
      return errorResponse(413, 'Request body exceeds 1 MiB.');
    }
    return errorResponse(400, 'Expected a JSON request body.');
  }
  if (typeof body === 'string') {
    try {
      body = JSON.parse(body);
    } catch {
      return errorResponse(400, 'Expected a JSON request body.');
    }
  }
  if (!isRecord(body) || typeof body.text !== 'string' || !body.text.trim()) {
    return errorResponse(400, 'Enter a transaction description.');
  }

  const { text, today, subcategories } = body;
  // Older clients can omit today. Current clients always send their local calendar date.
  const todayKey = typeof today === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(today)
    ? today : new Date().toISOString().slice(0, 10);

  const categoryContext: string[] = [];
  if (isRecord(subcategories)) {
    for (const category of CATEGORY_NAMES) {
      const items: unknown = subcategories[category];
      if (!Array.isArray(items)) continue;
      const names = items.flatMap(item => isRecord(item) && typeof item.name === 'string' && item.name.trim()
        ? [item.name] : []);
      if (names.length) categoryContext.push(`- ${category}: ${names.join(', ')}`);
    }
  }
  const context = categoryContext.length
    ? `Existing subcategories:\n${categoryContext.join('\n')}`
    : 'The user has no subcategories yet.';

  if (!apiKey) return errorResponse(500, 'Transaction parsing is unavailable.');
  try {
    const ai = new GoogleGenAI({ apiKey });
    const response = await ai.models.generateContent({
      model: 'gemini-2.5-flash',
      contents: `Parse this transaction. Reuse an existing subcategory if it fits, and suggest a new one only if none fits. Use Income for income. For spending, choose Expenses, Bills, Debts, Savings, or Investments. ${context}\nToday's date is ${todayKey}.\nTransaction: ${JSON.stringify(text)}`,
      config: { responseMimeType: 'application/json', responseSchema: schema },
    });
    const proposal = decodeParsedTransaction(JSON.parse(response.text ?? ''));
    if (proposal) return { status: 200, body: proposal };
  } catch {
    // Provider responses can include user input. Keep them out of logs and API errors.
  }
  return errorResponse(502, 'Failed to parse transaction.');
}
