import { Text } from '../../../kit/Text';
import { Treemap, ResponsiveContainer, Tooltip } from 'recharts';

interface ModelEntry {
  model: string;
  count: number;
  avg_price: number;
}

function TreemapCell({ x, y, width, height, model, count, lightness }: {
  x: number; y: number; width: number; height: number;
  model: string; count: number; lightness: number;
}) {
  if (width < 2 || height < 2) return null;
  const number = count.toLocaleString();
  const showLabel = width >= model.length * 8.5 + 12 && height >= 24;
  const showCount = showLabel && width >= number.length * 8.5 + 12 && height >= 40;
  const ink = lightness < 46 ? '#fff' : '#000';

  return (
    <g>
      <title>{model} · {number} priced records</title>
      <rect x={x} y={y} width={width} height={height} fill={`hsl(0, 0%, ${lightness}%)`} stroke="var(--bg)" strokeWidth={2} />
      {showLabel && (
        <text
          x={x + 5} y={y + 16} stroke="none" fill={ink}
          style={{ fontFamily: 'var(--font-mono)', fontSize: 'var(--text-caption)', fontWeight: 700 }}
        >
          {model}
          {showCount && <tspan x={x + 5} dy="1.25em" fontWeight={400}>{number}</tspan>}
        </text>
      )}
    </g>
  );
}

export function HeartbeatModelBar({ models, total, onModelClick }: {
  total: number;
  models: ModelEntry[];
  onModelClick?: (model: string) => void;
}) {
  const shown = models.reduce((sum, m) => sum + m.count, 0);
  if (!models.length || !Number.isSafeInteger(shown) || shown <= 0 || shown > total) return null;

  const data = models.map(m => ({ ...m, name: m.model, size: m.count }));

  return (
    <div style={{ width: '100%' }}>
      <Text as="div" role="caption">
        {models.length} leading model {models.length === 1 ? 'group' : 'groups'} · {shown.toLocaleString()} of {total.toLocaleString()} priced records
      </Text>
      <div
        style={{ width: '100%', height: 160, cursor: onModelClick ? 'pointer' : 'default' }}
      >
        <ResponsiveContainer width="100%" height={160}>
          <Treemap
            data={data}
            dataKey="size"
            stroke="var(--bg)"
            content={({ x, y, width, height, name, value, depth, index }) => depth === 1 ? (
              <TreemapCell
                x={x} y={y} width={width} height={height} model={name} count={value}
                lightness={Math.round(20 + (index / Math.max(data.length - 1, 1)) * 55)}
              />
            ) : <g />}
            isAnimationActive={false}
            onClick={onModelClick && (node => { if (node.depth === 1) onModelClick(node.name); })}
          >
            <Tooltip
              content={({ payload }) => {
                const d = payload?.[0]?.payload;
                if (!d) return null;
                return (
                  <div style={{
                    fontFamily: 'var(--font-family)',
                    fontSize: 'var(--text-caption)',
                    padding: '4px 8px',
                    border: '2px solid var(--border)',
                    background: 'var(--surface)',
                    color: 'var(--text)',
                  }}>
                    <strong>{d.name}</strong> · {d.value.toLocaleString()} priced records
                  </div>
                );
              }}
            />
          </Treemap>
        </ResponsiveContainer>
      </div>
    </div>
  );
}
