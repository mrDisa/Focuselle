import { checkout } from "./handler.mjs";

Deno.serve(checkout({
  origin: Deno.env.get("SUPABASE_URL"),
  publicKey: Deno.env.get("SUPABASE_ANON_KEY"),
  shop: Deno.env.get("FOCUSELLE_TEST_SHOP_ID"),
  key: Deno.env.get("FOCUSELLE_TEST_SHOP_KEY"),
  returnURL: Deno.env.get("FOCUSELLE_TEST_RETURN_URL"),
}));
