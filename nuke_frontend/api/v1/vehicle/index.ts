import type { VercelRequest, VercelResponse } from '@vercel/node';

export default function handler(_req: VercelRequest, res: VercelResponse) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Cache-Control', 'public, s-maxage=3600');

  return res.status(200).json({
    name: 'Nuke Vehicle API',
    version: '1.0',
    usage: {
      get_vehicle: {
        method: 'GET',
        path: '/api/v1/vehicle/{id}',
        description: 'Returns public vehicle data by UUID.',
        example: 'https://nuke.ag/api/v1/vehicle/14123fbf-7eb6-4dd6-b0ca-bbc83db06a28',
        fields: { sale_price: 'US dollars: the sold amount the vehicle page shows. Null when no sale is proven, when the amount is not trusted or when it could not be read. A sale abroad is converted, so this is not the amount in the currency of that sale.' },
      },
    },
    mcp: {
      endpoint: 'https://nuke.ag/mcp/advisor',
      server_card: 'https://nuke.ag/.well-known/mcp.json',
      description: 'Nuke Asset Advisor — read-only cited tools (find_asset, get_asset, get_history, …). Full connector remains at https://nuke.ag/mcp.',
    },
    docs: 'https://nuke.ag/developers',
  });
}
