export type CanadaBuysRecord = { referenceNumber:string; solicitationNumber:string; title:string; deadline:string; status:string; published:string; url:string|null };
export type ExistingOpportunity = { id:string; source_record_id:string|null; source_reference_id?:string|null; title:string };
export type ReconciliationMatch = { opportunity_id:string; matched_reference:string; title:string; deadline_at:string|null; is_open:boolean|null; notice_url:string|null };

export function parseCsv(input:string):string[][] {
  const rows:string[][]=[]; let row:string[]=[]; let cell=""; let quoted=false;
  for(let i=0;i<input.length;i++){const c=input[i];if(quoted){if(c==='"'&&input[i+1]==='"'){cell+='"';i++;}else if(c==='"')quoted=false;else cell+=c;}
    else if(c==='"')quoted=true;else if(c===","){row.push(cell);cell="";}else if(c==="\n"){row.push(cell.replace(/\r$/,""));if(row.some(v=>v.trim()))rows.push(row);row=[];cell="";}else cell+=c;}
  row.push(cell.replace(/\r$/,""));if(row.some(v=>v.trim()))rows.push(row);return rows;
}
function findColumn(headers:string[],patterns:RegExp[]){return headers.findIndex(h=>patterns.some(p=>p.test(h.toLowerCase())));}
function value(row:string[],i:number){return i>=0?String(row[i]||"").trim():"";}
function officialNoticeUrl(raw:string):string|null {
  if(!raw)return null;
  try {
    const url=new URL(raw);
    if(url.protocol!=="https:"||url.hostname.toLowerCase()!=="canadabuys.canada.ca"||(url.port&&url.port!=="443")||url.pathname==="/"||url.username||url.password)return null;
    return url.toString();
  } catch { return null; }
}

export function parseCanadaBuysCsv(csv:string):{headers:string[];records:CanadaBuysRecord[]}{
  const rows=parseCsv(csv.replace(/^\uFEFF/,""));if(rows.length<2)throw new Error("CanadaBuys CSV contains no data rows.");
  const headers=rows[0].map(x=>x.trim());
  const c={
    reference:findColumn(headers,[/^referencenumber/,/numero.?reference/]),
    solicitation:findColumn(headers,[/^solicitationnumber/,/numero.?sollicitation/]),
    title:findColumn(headers,[/^title-titre-eng$/, /^title/, /^titre/]),
    deadline:findColumn(headers,[/^tenderclosingdate/,/date.?cloture/]),
    status:findColumn(headers,[/^tenderstatus.*-eng$/, /^tenderstatus/,/appel.?offres.?statut/]),
    published:findColumn(headers,[/^publicationdate/,/date.?publication/]),
    url:findColumn(headers,[/^noticeurl.*-eng$/, /^noticeurl/,/url.?avis/])
  };
  if(c.reference<0&&c.solicitation<0)throw new Error("CanadaBuys CSV is missing reference and solicitation number columns.");
  if(c.title<0||c.status<0)throw new Error("CanadaBuys CSV is missing title or tender-status columns.");
  const records=rows.slice(1).map(r=>({
    referenceNumber:value(r,c.reference),solicitationNumber:value(r,c.solicitation),title:value(r,c.title),
    deadline:value(r,c.deadline),status:value(r,c.status),published:value(r,c.published),url:officialNoticeUrl(value(r,c.url))
  })).filter(x=>x.title&&(x.referenceNumber||x.solicitationNumber));
  return {headers,records};
}
export function normalizeTitle(s:string){return s.normalize("NFKD").replace(/[\u0300-\u036f]/g,"").toLowerCase().replace(/[^a-z0-9]+/g," ").trim().replace(/\s+/g," ");}
function normalizeReference(s:string){return s.trim().toUpperCase().replace(/\s+/g,"");}
export function parseCanadaBuysDeadline(s:string):string|null{
  const v=s.trim();if(!v||/^\d{4}-\d{2}-\d{2}$/.test(v))return null;
  let candidate=v;
  if(!/(?:Z|[+-]\d{2}:?\d{2})$/i.test(candidate))candidate=candidate.replace(" ","T")+"-05:00";
  else candidate=candidate.replace(/([+-]\d{2})(\d{2})$/,"$1:$2");
  const ms=Date.parse(candidate);return Number.isFinite(ms)?new Date(ms).toISOString():null;
}
function classifyStatus(status:string,deadlineAt:string|null,nowMs:number):boolean|null{
  const normalized=status.trim().toLowerCase().replace(/\s+/g," ");
  if(/^(closed|close|cancelled|canceled|withdrawn|awarded|terminated|completed|expired|fermé|fermee|annulé|annule)$/i.test(normalized))return false;
  if(!/^(open|ouvert)$/i.test(normalized))return null;
  if(!deadlineAt)return null;
  const deadlineMs=Date.parse(deadlineAt);
  if(!Number.isFinite(deadlineMs))return null;
  return deadlineMs>nowMs;
}
export function reconcileExistingRecords(existing:ExistingOpportunity[],records:CanadaBuysRecord[],nowMs:number){
  const byRef=new Map<string,CanadaBuysRecord[]>();
  for(const record of records)for(const ref of [record.referenceNumber,record.solicitationNumber]){
    const key=normalizeReference(ref);if(!key)continue;const list=byRef.get(key)||[];list.push(record);byRef.set(key,list);
  }
  const matches:ReconciliationMatch[]=[];let unmatched=0;let titleMismatches=0;
  for(const item of existing){
    const keys=[item.source_record_id,item.source_reference_id].filter((x):x is string=>Boolean(x)).map(normalizeReference);
    if(!keys.length){unmatched++;continue;}
    const candidates=keys.flatMap(k=>byRef.get(k)||[]);
    if(!candidates.length){unmatched++;continue;}
    const stored=normalizeTitle(item.title);
    const match=candidates.find(r=>normalizeTitle(r.title)===stored);
    if(!match){titleMismatches++;continue;}
    const deadlineAt=parseCanadaBuysDeadline(match.deadline);
    const isOpen=classifyStatus(match.status,deadlineAt,nowMs);
    const ref=keys.find(k=>normalizeReference(match.referenceNumber)===k||normalizeReference(match.solicitationNumber)===k)
      ||normalizeReference(match.referenceNumber||match.solicitationNumber);
    matches.push({opportunity_id:item.id,matched_reference:ref,title:match.title,deadline_at:deadlineAt,is_open:isOpen,notice_url:match.url});
  }
  return {matches,unmatched,titleMismatches};
}
