import { createHandler, createConfirmationEditor } from "./handler.mjs";
const get = (name: string): string => {
  const value = Deno.env.get(name);
  if (!value) throw new Error("Missing required broker configuration: " + name);
  return value;
};
const origin = get("SUPABASE_URL").replace(/\/$/, "");
const serviceKey = get("SUPABASE_SERVICE_ROLE_KEY"); // server only; never returned
const path = "/functions/v1/telegram-broker";
const config = {
  origin, browserOrigin:get("BROKER_BROWSER_ORIGIN"),browserPage:Deno.env.get("BROKER_BROWSER_PAGE"), path, clientId:get("BROKER_CLIENT_ID"),clientSecret:get("BROKER_CLIENT_SECRET"),
  redirectUri:origin+"/auth/v1/callback",botName:get("BROKER_BOT_USERNAME"),
  botId:Number(get("BROKER_BOT_ID")),webhookSecret:get("BROKER_WEBHOOK_SECRET"),pinKey:get("BROKER_PIN_KEY"),
};
Deno.serve(createHandler(config, async (op: string, x: unknown) => {
  const r = await fetch(origin+"/rest/v1/rpc/focuselle_telegram_broker_step", {
    method:"POST",headers:{apikey:serviceKey,Authorization:"Bearer "+serviceKey,"Content-Type":"application/json"},
    body:JSON.stringify({op,x}),redirect:"error",signal:AbortSignal.timeout(6000),
  });
  if(!r.ok) throw new Error("Broker state unavailable");
  return await r.json();
}, createConfirmationEditor(Deno.env.get("FOCUSELLE_AVATAR_BOT_TOKEN"))));
