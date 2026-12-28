import { createAvatarHandler } from "./handler.mjs";
const get = (name:string):string => {
  const value = Deno.env.get(name);
  if (!value) throw new Error("Missing required avatar configuration: " + name);
  return value;
};
// Dedicated server-only secret. Never expose token, key or file URL.
Deno.serve(createAvatarHandler({
  origin:get("SUPABASE_URL").replace(/\/$/,""),
  serviceKey:get("SUPABASE_SERVICE_ROLE_KEY"),
  botToken:get("FOCUSELLE_AVATAR_BOT_TOKEN")
}));
