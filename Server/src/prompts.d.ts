// Tells TypeScript that importing a .md file gives you its text.
declare module "*.md" {
  const text: string;
  export default text;
}

declare module "*.html" {
  const content: string;
  export default content;
}
