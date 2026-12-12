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

export function pane(page: Page, row: number) {
  // Pinned library: first canvas in the plot cell is its data layer, not the overlay or scale.
  return page.locator('#chart table tr').nth(row).locator('td').nth(1).locator('canvas').first();
}