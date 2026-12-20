import installScript from '../../scripts/install.sh';

export interface Env {
  ASSETS: Fetcher;
}

const SCRIPT_HEADERS = {
  'Content-Type': 'text/plain; charset=utf-8',
  'Cache-Control': 'no-store',
  'X-Content-Type-Options': 'nosniff',
};

function isCurlUserAgent(userAgent: string | null): boolean {
  if (!userAgent) {
    return false;
  }
  return userAgent.trim().toLowerCase().startsWith('curl/');
}

function textResponse(
  body: string,
  status: number,
  method: string,
  extraHeaders?: Record<string, string>,
): Response {
  const headers = new Headers({
    'Content-Type': 'text/plain; charset=utf-8',
    'X-Content-Type-Options': 'nosniff',
    ...extraHeaders,
  });
  return new Response(method === 'HEAD' ? null : body, { status, headers });
}

function methodNotAllowed(): Response {
  return new Response('Method Not Allowed\n', {
    status: 405,
    headers: {
      Allow: 'GET, HEAD',
      'Content-Type': 'text/plain; charset=utf-8',
      'X-Content-Type-Options': 'nosniff',
    },
  });
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const { pathname } = url;
    const { method } = request;

    if (pathname === '/healthz') {
      if (method !== 'GET' && method !== 'HEAD') {
        return methodNotAllowed();
      }
      return textResponse('ok\n', 200, method, { 'Cache-Control': 'no-store' });
    }

    if (pathname === '/install.sh') {
      if (method !== 'GET' && method !== 'HEAD') {
        return methodNotAllowed();
      }
      return textResponse(installScript, 200, method, SCRIPT_HEADERS);
    }

    if (pathname === '/') {
      if (method !== 'GET' && method !== 'HEAD') {
        return methodNotAllowed();
      }
      if (isCurlUserAgent(request.headers.get('User-Agent'))) {
        return textResponse(installScript, 200, method, {
          ...SCRIPT_HEADERS,
          Vary: 'User-Agent',
        });
      }

      const assetUrl = new URL('/index.html', url);
      const assetReq = new Request(assetUrl.toString(), {
        method: 'GET',
        headers: request.headers,
      });
      const assetRes = await env.ASSETS.fetch(assetReq);
      const headers = new Headers(assetRes.headers);
      headers.set('Vary', 'User-Agent');
      headers.set('X-Content-Type-Options', 'nosniff');
      headers.set('Referrer-Policy', 'no-referrer');
      headers.set('Cache-Control', 'no-store');
      return new Response(method === 'HEAD' ? null : assetRes.body, {
        status: assetRes.status,
        headers,
      });
    }

    return textResponse('Not Found\n', 404, method);
  },
};
