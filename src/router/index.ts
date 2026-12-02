import { createMemoryHistory, createRouter, createWebHashHistory } from 'vue-router';

const router = createRouter({
  history: typeof window !== 'undefined' ? createWebHashHistory() : createMemoryHistory(),
  routes: [
    {
      path: '/',
      redirect: '/home',
    },
    {
      path: '/home',
      name: 'home',
      component: () => import('@/views/HomeView.vue'),
      meta: { tab: 'home', depth: 0, title: 'Home' },
    },
    {
      path: '/library',
      name: 'library',
      component: () => import('@/views/LibraryView.vue'),
      meta: { tab: 'library', depth: 0, title: 'Library' },
    },
    {
      path: '/search',
      name: 'search',
      component: () => import('@/views/SearchView.vue'),
      meta: { tab: 'search', depth: 0, title: 'Search' },
    },
    {
      path: '/playlist/:id',
      name: 'playlist',
      component: () => import('@/views/PlaylistDetailView.vue'),
      meta: { tab: 'library', depth: 1, title: 'Playlist' },
    },
    {
      path: '/daily',
      name: 'daily',
      component: () => import('@/views/DailyRecommendView.vue'),
      meta: { tab: 'home', depth: 1, title: 'Daily' },
    },
    {
      path: '/fm',
      name: 'fm',
      component: () => import('@/views/PersonalFmView.vue'),
      meta: { tab: 'home', depth: 1, title: 'PersonalFm' },
    },
    {
      path: '/rankings',
      name: 'rankings',
      component: () => import('@/views/RankingsView.vue'),
      meta: { tab: 'home', depth: 1, title: 'Rankings' },
    },
    {
      path: '/rank/:id',
      name: 'rank-detail',
      component: () => import('@/views/RankDetailView.vue'),
      meta: { tab: 'home', depth: 2, title: 'Rank' },
    },
    {
      path: '/new-songs',
      name: 'new-songs',
      component: () => import('@/views/NewSongsView.vue'),
      meta: { tab: 'home', depth: 1, title: 'NewSongs' },
    },
    {
      path: '/recent',
      name: 'recent',
      component: () => import('@/views/RecentPlaysView.vue'),
      meta: { tab: 'library', depth: 1, title: 'Recent' },
    },
    {
      path: '/artist/:id',
      name: 'artist',
      component: () => import('@/views/ArtistDetailView.vue'),
      meta: { tab: 'search', depth: 1, title: 'Artist' },
    },
    {
      path: '/album/:id',
      name: 'album',
      component: () => import('@/views/AlbumDetailView.vue'),
      meta: { tab: 'search', depth: 2, title: 'Album' },
    },
    {
      path: '/plugin/:id',
      name: 'plugin-page',
      component: () => import('@/views/PluginPageView.vue'),
      meta: { tab: 'library', depth: 1, title: 'Plugin' },
    },
  ],
});

export default router;
