import { assertEquals } from "jsr:@std/assert@1";
import { assertScheduledSourceAllowed } from "./source-rights-preflight.ts";
const productionRegistryRow = {
 id:"75a7b4ff-53bd-4820-972e-5887099f6e3b", organization_id:"fe577b61-ce5a-4a47-9663-32cf9a19b2d7",
 source_name:"CanadaBuys federal tender opportunities",
 source_url:"https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv",
 enabled:true, rights_status:"open_data", access_mode:"public_no_key", health_status:"healthy",
 permitted_fields:["notice_title","buyer","publication_date","closing_date","notice_url"]
};
Deno.test("CanadaBuys preflight passes exact production identity and only permitted fields", async () => {
 let rpcName="", rpcArgs:Record<string,unknown>={};
 const db={rpc(name:string,args:Record<string,unknown>){rpcName=name;rpcArgs=args;return Promise.resolve({data:productionRegistryRow.id,error:null});}};
 const result=await assertScheduledSourceAllowed(db,productionRegistryRow.organization_id,productionRegistryRow.source_name,productionRegistryRow.source_url,["notice_title","buyer","publication_date","closing_date","notice_url"]);
 assertEquals(result,productionRegistryRow.id);
 assertEquals(rpcName,"velora_assert_source_ingestion_allowed");
 assertEquals(rpcArgs,{p_organization_id:productionRegistryRow.organization_id,p_source_name:productionRegistryRow.source_name,p_source_url:productionRegistryRow.source_url,p_required_fields:productionRegistryRow.permitted_fields});
});
