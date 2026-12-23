// SPDX-License-Identifier: Apache-2.0
import { defineConfig } from '@playwright/test';
import terminal from './playwright.config.ts';

export default defineConfig({ ...terminal, testMatch: ['history.spec.ts', 'minute.spec.ts'],
  outputDir: '../../build/history-terminal/browser-results' });