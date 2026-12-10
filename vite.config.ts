import path from 'path';
import { defineConfig, loadEnv } from 'vite';
import react from '@vitejs/plugin-react';
import { parseTransactionRequest, RequestBodyTooLargeError } from './services/parseTransactionServer';

export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, '.', '');
  return {
    server: {
      port: 3000,
      host: true,
    },
    plugins: [
      react(),
      {
        name: 'dev-api-parse-transaction',
        configureServer(server) {
          server.middlewares.use('/api/parse-transaction', async (req, res) => {
            const result = await parseTransactionRequest(req.method, req.headers.authorization, async () => {
              // Cap the raw request before JSON parsing. The production host caps its own body.
              const chunks: Buffer[] = [];
              let length = 0;
              // Keep the socket open long enough to send the 413 response.
              for await (const chunk of req.iterator({ destroyOnReturn: false })) {
                length += chunk.length;
                if (length > 1024 * 1024) throw new RequestBodyTooLargeError();
                chunks.push(chunk);
              }
              return Buffer.concat(chunks).toString('utf8');
            }, env.GEMINI_API_KEY);

            res.statusCode = result.status;
            if (result.status === 413) res.setHeader('Connection', 'close');
            res.setHeader('Content-Type', 'application/json');
            res.end(JSON.stringify(result.body));
          });
        },
      },
    ],
    resolve: {
      alias: {
        '@': path.resolve(__dirname, '.'),
      },
    },
  };
});
