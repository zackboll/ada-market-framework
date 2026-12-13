// SPDX-License-Identifier: Apache-2.0
import { defineConfig } from '@playwright/test';
import terminal from './playwright.config.ts';

export default defineConfig({ ...terminal, testMatch: 'research.spec.ts', timeout: 65_000,
  outputDir: '../../build/research-terminal/browser-results' });