// Local source only. Deliberately fail closed until the owner approves an
// independently verified live provider, NPD receipts, consent UI and deployment.
import {BillingService,billingHandler,supabaseBillingStore,yooProvider} from "../_shared/billing-service.mjs";
const launchReady=false; // Must stay false until all release gates have been reviewed.
const enabled=Deno.env.get("FOCUSELLE_BILLING_ENABLED")==="yes";
const test=Deno.env.get("FOCUSELLE_BILLING_MODE")==="test";
const origin=Deno.env.get("SUPABASE_URL")??"";
const publicKey=Deno.env.get("SUPABASE_ANON_KEY")??"";
if(!launchReady){
 Deno.serve(()=>Response.json({error:"billing_disabled"},{status:503}));
}else{
 const mode=Deno.env.get("FOCUSELLE_BILLING_MODE");
 if(mode!=="test"&&mode!=="live")throw Error("Explicit payment mode required");
 const provider=yooProvider({shop:Deno.env.get("FOCUSELLE_BILLING_SHOP_ID")??"",key:Deno.env.get("FOCUSELLE_BILLING_KEY")??"",test,returnURL:"https://mrdisa.github.io/Focuselle/payment-return.html"});
 const store=supabaseBillingStore({origin,key:Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")??""});
 const service=new BillingService({store,provider,test,enabled});
 Deno.serve(billingHandler({service,origin,publicKey}));
}
