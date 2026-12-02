import type { NextConfig } from "next";
import dotenv from "dotenv";

dotenv.config({ path: "../../.env" });

const nextConfig: NextConfig = {
  // The C2 engine is a workspace package shipped as TypeScript source.
  transpilePackages: ["@secure-ev-web/c2-core"],
  // Hide the floating "N Issues" dev badge (it covers table footers in demos).
  // Runtime errors still open the dev overlay; demos should use `pnpm start:web`.
  devIndicators: false,
};

export default nextConfig;
