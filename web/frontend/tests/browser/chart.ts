// SPDX-License-Identifier: Apache-2.0
import type { Locator, Page } from '@playwright/test';

export const pixels = (canvas: Locator) => canvas.evaluate(node => {
  if (!(node instanceof HTMLCanvasElement)) throw new Error('Expected canvas');
  const { width, height } = node;
  const data = node.getContext('2d')?.getImageData(0, 0, width, height).data;
  if (!data) return { rising: 0, falling: 0, right: -1 };
  let rising = 0;
  let falling = 0;
  let right = -1;
  for (let offset = 0; offset < data.length; offset += 4) {
    const r = data[offset], g = data[offset + 1], b = data[offset + 2], a = data[offset + 3];
    if (a === 255 && ((r === 54 && g === 200 && b === 163) || (r === 244 && g === 123 && b === 132))) {
      if (r === 54) rising++; else falling++;
      right = Math.max(right, (offset / 4) % width);
    }
  }
  return { rising, falling, right };
});

// Opaque pixels of one exact study color.
export const painted = (canvas: Locator, color: string) => canvas.evaluate((node, hex) => {
  const { width, height } = node as HTMLCanvasElement;
  const data = (node as HTMLCanvasElement).getContext('2d')!.getImageData(0, 0, width, height).data;
  const [r, g, b] = [1, 3, 5].map(at => parseInt(hex.slice(at, at + 2), 16));
  let count = 0;
  for (let i = 0; i < data.length; i += 4) if (data[i] === r && data[i + 1] === g && data[i + 2] === b && data[i + 3] === 255) count++;
  return count;
}, color);

export function pane(page: Page, row: number) {
  // Pinned library: first canvas in the plot cell is its data layer, not the overlay or scale.
  return page.locator('#chart table tr').nth(row).locator('td').nth(1).locator('canvas').first();
}