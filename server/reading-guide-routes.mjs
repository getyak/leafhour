import {readingGuideCopy} from './reading-guide-copy.mjs';

export const readingGuideLocales = [
  {lang: 'en', prefix: '', label: 'English'},
  {lang: 'zh-Hans', prefix: '/zh-hans', label: '简体中文'},
];
export const readingGuideHref = (slug, prefix) => prefix + '/guides/' + slug;

export const readingGuideRoutes = Object.keys(readingGuideCopy).flatMap(slug =>
  readingGuideLocales.map(locale => ({...locale, slug, pathname: readingGuideHref(slug, locale.prefix)})),
);
