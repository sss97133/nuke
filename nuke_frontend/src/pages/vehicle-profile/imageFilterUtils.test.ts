import { describe, expect, it } from 'vitest';
import { isPromoGraphic } from './imageFilterUtils';

const carWeek =
  'https://bringatrailer.com/wp-content/uploads/2025/07/1995_porsche_911-carrera-rs_Mohr-Imports-Welcome-to-Car-Week-Cards-01-32931.png';
const carWeekLater =
  'https://bringatrailer.com/wp-content/uploads/2025/07/1995_porsche_911-carrera-rs_Mohr-Imports-Welcome-to-Car-Week-Cards-03-78366.png';
const beauty =
  'https://bringatrailer.com/wp-content/uploads/2025/07/1995_porsche_911-carrera-rs_porsche-993-rs-black-45-72450.jpg';
const pngPhoto =
  'https://bringatrailer.com/wp-content/uploads/2025/07/1995_porsche_911-carrera-rs_1995-Porsche-993-RS-1-72369.png';

describe('isPromoGraphic', () => {
  it('recognizes the 911 RS Monterey Car Week postcards from the stored URL', () => {
    expect(isPromoGraphic(carWeek)).toBe(true);
    expect(isPromoGraphic(carWeekLater)).toBe(true);
  });

  it('does not treat a vehicle photograph as a promo card, including PNG listing photos', () => {
    expect(isPromoGraphic(beauty)).toBe(false);
    expect(isPromoGraphic(pngPhoto)).toBe(false);
    expect(isPromoGraphic('https://images.example/ext_front_driver.jpg')).toBe(false);
  });

  it('reads filename and caption metadata when the URL itself is generic', () => {
    expect(isPromoGraphic('https://cdn.example/img/32931.png', { filename: 'Welcome-to-Car-Week-Cards-01.png' })).toBe(true);
    expect(isPromoGraphic('https://cdn.example/img/32931.png', { caption: 'Monterey Car Week postcard' })).toBe(true);
    expect(isPromoGraphic('https://cdn.example/img/32931.png', { category: 'promo' })).toBe(true);
    expect(isPromoGraphic('https://cdn.example/img/32931.png', { category: 'general' })).toBe(false);
  });

  it('is false for empty input', () => {
    expect(isPromoGraphic(null)).toBe(false);
    expect(isPromoGraphic('')).toBe(false);
    expect(isPromoGraphic(undefined)).toBe(false);
  });
});
