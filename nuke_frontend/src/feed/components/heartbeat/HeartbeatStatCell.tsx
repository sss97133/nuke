import { Text } from '../../../kit/Text';

export function HeartbeatStatCell({
  label,
  value,
  color,
}: {
  label: string;
  value: string;
  color?: string;
}) {
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '3px' }}>
      <Text role="caption">{label}</Text>
      <strong style={{ color: color ?? 'var(--text)', fontVariantNumeric: 'tabular-nums' }}>
        <Text role="body">{value}</Text>
      </strong>
    </div>
  );
}
