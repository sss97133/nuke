/// <reference types="vite/client" />

declare module 'virtual:discovery-archive' {
  const edition: ReturnType<typeof import('./pages/market/auctionArchiveStudy').auctionEdition>;
  export default edition;
}

declare module '*.md?raw' {
  const content: string;
  export default content;
}
