import rss from '@astrojs/rss';
import type { APIRoute } from 'astro';
import { getPosts, postUrl } from '../lib/posts';

export const GET: APIRoute = async ({ site }) => {
  if (!site) throw new Error('site origin is missing');

  const posts = await getPosts();

  return rss({
    title: 'Vincent Thomas',
    description: 'Writing by Vincent Thomas.',
    site,
    items: posts.map((post) => ({
      title: post.data.title,
      pubDate: post.data.date,
      description: post.data.description,
      link: postUrl(post.id),
    })),
    customData: '<language>en</language>',
  });
};
