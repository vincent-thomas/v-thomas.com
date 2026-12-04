// @ts-check
import { defineConfig } from 'astro/config';
import markdoc from '@astrojs/markdoc';
import { satteri } from '@astrojs/markdown-satteri';
import Slugger from 'github-slugger';

const sluggers = new WeakMap();

// https://astro.build/config
export default defineConfig({
  site: 'https://v-thomas.com',
  integrations: [markdoc({ allowHTML: true })],
  markdown: {
    processor: satteri({
      hastPlugins: [
        {
          name: 'post-heading-links',
          element: {
            filter: ['h1', 'h2', 'h3', 'h4', 'h5', 'h6'],
            visit(node, ctx) {
              let slugger = sluggers.get(ctx.data);
              if (!slugger) {
                slugger = new Slugger();
                sluggers.set(ctx.data, slugger);
              }

              const existingId = node.properties?.id;
              const slug =
                typeof existingId === 'string'
                  ? existingId
                  : slugger.slug(ctx.textContent(node));
              if (!slug) return;

              let hasLink = false;
              if (node.tagName === 'h1' || node.tagName === 'h2') {
                const queue = [...node.children];
                for (const child of queue) {
                  if (child.type === 'element') {
                    if (child.tagName === 'a') {
                      hasLink = true;
                      break;
                    }
                    queue.push(...child.children);
                  }
                }
              }

              if ((node.tagName !== 'h1' && node.tagName !== 'h2') || hasLink) {
                if (typeof existingId !== 'string') {
                  ctx.setProperty(node, 'id', slug);
                }
                return;
              }

              return {
                type: 'element',
                tagName: node.tagName,
                properties: { ...node.properties, id: slug },
                children: [
                  {
                    type: 'element',
                    tagName: 'a',
                    properties: { href: `#${slug}` },
                    children: [...node.children],
                  },
                ],
              };
            },
          },
        },
      ],
    }),
  },
});
