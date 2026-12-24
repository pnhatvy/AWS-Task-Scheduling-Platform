import { build } from "esbuild";
import { rm, mkdir } from "node:fs/promises";

const functions = ["demo-api", "worker", "job-api", "execution-api", "activation-recovery"];

await rm("dist", { recursive: true, force: true });

for (const name of functions) {
  await mkdir(`dist/${name}`, { recursive: true });

  await build({
    entryPoints: [`functions/${name}/index.mjs`],
    outfile: `dist/${name}/index.mjs`,
    bundle: true,
    platform: "node",
    target: "node22",
    format: "esm",
    minify: false,
    sourcemap: false,
    banner: {
      js: 'import { createRequire } from "node:module"; const require = createRequire(import.meta.url);',
    },
    logLevel: "info",
  });

  console.log(`Build completed: ${name}`);
}

console.log("All Lambda functions built successfully.");
