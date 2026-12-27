import { appendFileSync } from 'node:fs';

const serviceUrlRaw = process.env.SERVICE_URL?.trim();
const tag = process.env.PREVIEW_TAG?.trim();
if (!serviceUrlRaw || !tag) {
  throw new Error('Preview site URL requires SERVICE_URL and PREVIEW_TAG');
}

if (!/^[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(tag)) {
  throw new Error(`Unexpected preview tag: ${tag}`);
}

const serviceUrl = new URL(serviceUrlRaw);
if (serviceUrl.protocol !== 'https:') {
  throw new Error(`SERVICE_URL must use https:, got ${serviceUrlRaw}`);
}

const [firstLabel, ...restLabels] = serviceUrl.hostname.split('.');
if (!firstLabel || restLabels.length === 0) {
  throw new Error(`Unexpected Cloud Run host: ${serviceUrl.hostname}`);
}

const taggedFirstLabel = `${tag}---${firstLabel}`;
if (taggedFirstLabel.length > 63) {
  throw new Error(`Preview hostname label exceeds 63 characters: ${taggedFirstLabel}`);
}

const previewUrl = `https://${taggedFirstLabel}.${restLabels.join('.')}`;
console.log(`Preview site URL: ${previewUrl}`);

const output = process.env.GITHUB_OUTPUT;
if (!output) throw new Error('GITHUB_OUTPUT is not set');
appendFileSync(output, `url=${previewUrl}\n`);
