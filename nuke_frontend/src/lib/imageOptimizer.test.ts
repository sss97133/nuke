import { describe, expect, it } from 'vitest';
import { getBatPhotoPreviewUrl, getLightboxImageUrl, optimizeImageUrl } from './imageOptimizer';

describe('gallery previews', () => {
  const original = 'https://bringatrailer.com/wp-content/uploads/2025/10/car%20one.JPEG';
  it('uses the existing width variants for the same upload', () => {
    expect(getBatPhotoPreviewUrl(original, 'medium')).toBe(original + '?w=600');
    expect(getBatPhotoPreviewUrl(original, 'large')).toBe(original + '?w=1200');
  });
  it.each([
    original + '?w=300', original + '?signature=keep', original + '#crop', original + '.svg',
    original.replace('bringatrailer.com', 'bringatrailer.com.untrusted.test'),
    original.replace('uploads', 'private'), original.replace('https:', 'http:'),
    'https://synthetic.supabase.co/storage/v1/object/public/photos/a.jpg', '',
  ])('does not rewrite %s', url => {
    expect(getBatPhotoPreviewUrl(url, 'medium')).toBeNull();
  });
});

describe('lightbox capture display', () => {
  it.each(['HEIC', 'heif'])('renders a public %s capture without cropping either dimension', extension => {
    const source = `https://synthetic.supabase.co/storage/v1/object/public/photos/a%20b.${extension}?download=original`;
    const result = new URL(getLightboxImageUrl(source));
    expect(result.pathname).toBe(`/storage/v1/render/image/public/photos/a%20b.${extension}`);
    expect(Object.fromEntries(result.searchParams)).toEqual({ download: 'original', width: '1800', height: '1800', quality: '90', resize: 'contain', format: 'origin' });
    expect(source).toContain('/object/public/');
  });
  it.each([
    'https://synthetic.supabase.co/storage/v1/object/public/photos/photo.jpg',
    'https://synthetic.supabase.co/storage/v1/object/sign/photos/photo.HEIC?token=synthetic',
    'https://synthetic.supabase.co/storage/v1/render/image/public/photos/photo.HEIC?width=900&resize=contain',
    'https://images.test/photo.HEIC',
    'https://synthetic.supabase.co.untrusted.test/storage/v1/object/public/photos/photo.HEIC',
    'data:image/jpeg;base64,synthetic',
    '/photos/photo.HEIC',
  ])('preserves already displayable, private and external source %s', source => {
    expect(getLightboxImageUrl(source)).toBe(source);
  });
});

describe('card-size resize by host', () => {
  it.each([
    ['https://bringatrailer.com/wp-content/uploads/2024/01/a.jpg?fit=940%2C627', 'https://bringatrailer.com/wp-content/uploads/2024/01/a.jpg?w=600'],
    ['https://assets.basta.app/accounts/synthetic/images/synthetic-id', 'https://assets.basta.app/accounts/synthetic/images/synthetic-id?width=600'],
    ['https://images.test/photo.jpg', 'https://images.test/photo.jpg'],
    ['https://assets.basta.app.untrusted.test/images/a', 'https://assets.basta.app.untrusted.test/images/a'],
  ])('%s', (source, expected) => {
    expect(optimizeImageUrl(source, 'medium')).toBe(expected);
  });
});
