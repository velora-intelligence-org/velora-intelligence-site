import { parseCanadaBuysCsv, parseCanadaBuysDeadline, reconcileExistingRecords, isCanadaBuysClaimDue, evaluateCanadaBuysSourceRights, CANADABUYS_REQUIRED_ACTIONS, CANADABUYS_REQUIRED_FIELDS } from "./csv-utils.ts";

Deno.test("parses bilingual CanadaBuys headers and quoted CSV fields",()=>{
  const csv=[
    "referenceNumber-numeroReference,solicitationNumber-numeroSollicitation,title-titre-eng,tenderClosingDate-dateCloture,tenderStatus-tenderStatut-eng,publicationDate-datePublication,noticeURL-urlAvis-eng,contractingEntityName-nomEntiteContractante,procurementCategory-categorieApprovisionnement",
    'REF-100,SOL-100,"Road maintenance, phase 2",2027-01-20T17:00:00-05:00,Open,2026-12-20T09:00:00-05:00,https://canadabuys.canada.ca/notices/100,Public Works,Construction'
  ].join("\n");
  const parsed=parseCanadaBuysCsv(csv);
  if(parsed.records.length!==1)throw new Error("Expected one parsed record.");
  const row=parsed.records[0];
  if(row.referenceNumber!=="REF-100"||row.solicitationNumber!=="SOL-100"||row.title!=="Road maintenance, phase 2"||
     row.status!=="Open"||row.buyer!=="Public Works"||row.category!=="Construction")throw new Error("Parsed record fields did not match the CSV.");
  if("description" in row)throw new Error("Free-text tender description must not be ingested.");
});

Deno.test("closing-date parser rejects date-only and malformed timestamps",()=>{
  if(parseCanadaBuysDeadline("2027-01-20")!==null)throw new Error("Date-only close dates must remain inconclusive.");
  if(parseCanadaBuysDeadline("not-a-date")!==null)throw new Error("Malformed close dates must remain inconclusive.");
  if(!parseCanadaBuysDeadline("2027-01-20T17:00:00-05:00"))throw new Error("Timestamp with explicit timezone should parse.");
});

Deno.test("closing-date parser rejects impossible calendar, clock and timezone components",()=>{
  for(const invalid of [
    "2027-02-30T17:00:00-05:00",
    "2027-13-01T17:00:00-05:00",
    "2027-04-31T17:00:00-05:00",
    "2027-01-20T24:00:00-05:00",
    "2027-01-20T17:60:00-05:00",
    "2027-01-20T17:00:60-05:00",
    "2027-01-20T17:00:00+15:00",
    "2027-01-20T17:00:00+14:30",
    "2027-01-20T17:00:00+05:60"
  ])if(parseCanadaBuysDeadline(invalid)!==null)throw new Error("Impossible timestamp was accepted: "+invalid);
  if(parseCanadaBuysDeadline("2027-02-29T17:00:00Z")!==null)throw new Error("Non-leap-year February 29 was accepted.");
  if(!parseCanadaBuysDeadline("2028-02-29T17:00:00Z"))throw new Error("Valid leap-day timestamp should parse.");
  if(!parseCanadaBuysDeadline("2027-01-20T17:00:00-0500"))throw new Error("Compact valid timezone offset should parse.");
});

Deno.test("matches official references and titles; marks closed or past-deadline notices not open",()=>{
  const records=[
    {referenceNumber:"REF-100",solicitationNumber:"SOL-100",title:"Road maintenance, phase 2",deadline:"2027-01-20T17:00:00-05:00",status:"Open",published:"2026-12-20",url:null,buyer:"Public Works",category:"Construction"},
    {referenceNumber:"REF-200",solicitationNumber:"SOL-200",title:"Bridge repair",deadline:"2026-12-01T17:00:00-05:00",status:"Open",published:"2026-11-01",url:null,buyer:"Transport",category:"Construction"},
    {referenceNumber:"REF-300",solicitationNumber:"SOL-300",title:"Closed supply notice",deadline:"2027-01-20T17:00:00-05:00",status:"Closed",published:"2026-12-20",url:null,buyer:"Health",category:"Goods"},
    {referenceNumber:"REF-400",solicitationNumber:"SOL-400",title:"Date-only close notice",deadline:"2027-01-20",status:"Open",published:"2026-12-20",url:null,buyer:"Works",category:"Construction"},
    {referenceNumber:"REF-500",solicitationNumber:"SOL-500",title:"Unknown status notice",deadline:"2027-01-20T17:00:00-05:00",status:"Pending",published:"2026-12-20",url:null,buyer:"Works",category:"Construction"}
  ];
  const existing=[
    {id:"1",source_record_id:"REF-100",source_reference_id:"SOL-100",title:"Road maintenance, phase 2"},
    {id:"2",source_record_id:"REF-200",source_reference_id:"SOL-200",title:"Bridge repair"},
    {id:"3",source_record_id:"REF-300",source_reference_id:"SOL-300",title:"Closed supply notice"},
    {id:"4",source_record_id:"REF-999",source_reference_id:null,title:"Unmatched"},
    {id:"5",source_record_id:"REF-100",source_reference_id:null,title:"Different title"},
    {id:"6",source_record_id:"REF-400",source_reference_id:"SOL-400",title:"Date-only close notice"},
    {id:"7",source_record_id:"REF-500",source_reference_id:"SOL-500",title:"Unknown status notice"}
  ];
  const result=reconcileExistingRecords(existing,records,Date.parse("2026-12-29T12:00:00Z"));
  const byId=new Map(result.matches.map(x=>[x.opportunity_id,x]));
  if(byId.get("1")?.is_open!==true)throw new Error("Future open notice should be verified open.");
  if(byId.get("2")?.is_open!==false)throw new Error("Past deadline must not be verified open.");
  if(byId.get("3")?.is_open!==false)throw new Error("Closed status must not be verified open.");
  if(byId.has("6")||byId.has("7")||result.inconclusive!==2)
    throw new Error("Ambiguous close dates and unknown statuses must remain inconclusive.");
  if(result.unmatched!==1||result.titleMismatches!==1)throw new Error("Unmatched and title-mismatch counts are incorrect.");
});

Deno.test("expired running claim is recoverable despite recent last_checked_at",()=>{
  const now=Date.parse("2026-12-30T12:00:00Z");
  if(!isCanadaBuysClaimDue({connectorState:"running",nextCheckAt:"2026-12-30T11:30:00Z",lastCheckedAt:"2026-12-30T11:00:00Z",refreshMinutes:1440,nowMs:now}))
    throw new Error("An abandoned running claim must be reclaimable after its lease expires.");
});
Deno.test("active running claim remains exclusively reserved",()=>{
  const now=Date.parse("2026-12-30T12:00:00Z");
  if(isCanadaBuysClaimDue({connectorState:"running",nextCheckAt:"2026-12-30T12:30:00Z",lastCheckedAt:"2026-12-30T11:00:00Z",refreshMinutes:1440,nowMs:now}))
    throw new Error("An unexpired running claim must not be reclaimed.");
});
Deno.test("successful connector cadence still respects the daily next-check schedule",()=>{
  const now=Date.parse("2026-12-30T12:00:00Z");
  if(isCanadaBuysClaimDue({connectorState:"connected",nextCheckAt:"2026-12-31T12:00:00Z",lastCheckedAt:"2026-12-30T11:00:00Z",refreshMinutes:1440,nowMs:now}))
    throw new Error("A successful run must not be repeated before its daily next-check time.");
});

Deno.test("current production CanadaBuys rights scope fails closed before external fetch",()=>{
  const url="https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv";
  const intake={
    source_kind:"dataset",access_mode:"public_feed",auth_required:false,rights_status:"permitted",
    automation_allowed:true,status:"connected",source_url:url,
    permitted_actions:["discover","ingest","read_public_records"],refresh_interval_minutes:360
  };
  const registry={
    enabled:true,health_status:"healthy",rights_status:"open_data",access_mode:"public_no_key",source_url:url,
    terms_url:"https://open.canada.ca/en/open-government-licence-canada",rate_limit_policy:"one sequential fetch per 24 hours",
    permitted_fields:["notice_title","buyer","publication_date","closing_date","notice_url"],
    refresh_interval_minutes:1440
  };
  const result=evaluateCanadaBuysSourceRights(intake,registry,url);
  if(result.allowed)throw new Error("Current production source scope must not authorize this adapter.");
  if(!result.missingActions.includes("verify_current_status"))throw new Error("Missing current-status action was not detected.");
  if(!result.missingFields.includes("reference_number")||!result.missingFields.includes("tender_status"))
    throw new Error("Unapproved reference/status fields were not detected.");
  if(intake.refresh_interval_minutes!==360)throw new Error("The test must preserve the production refresh value.");
});
Deno.test("expanded source rights must explicitly authorize every action, field and daily cadence",()=>{
  const url="https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv";
  const intake={
    source_kind:"dataset",access_mode:"public_feed",auth_required:false,rights_status:"permitted",
    automation_allowed:true,status:"connected",source_url:url,
    permitted_actions:CANADABUYS_REQUIRED_ACTIONS,refresh_interval_minutes:1440
  };
  const registry={
    enabled:true,health_status:"healthy",rights_status:"open_data",access_mode:"public_no_key",source_url:url,
    terms_url:"https://open.canada.ca/en/open-government-licence-canada",rate_limit_policy:"one sequential fetch per 24 hours",
    permitted_fields:CANADABUYS_REQUIRED_FIELDS,refresh_interval_minutes:1440
  };
  if(!evaluateCanadaBuysSourceRights(intake,registry,url).allowed)
    throw new Error("A fully approved source scope should pass the rights evaluator.");
});
