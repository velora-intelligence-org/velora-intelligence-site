import { assertEquals } from "jsr:@std/assert@1";
import { parseCanadaBuysCsv, parseCanadaBuysDeadline, reconcileExistingRecords } from "./csv-utils.ts";

Deno.test("parses quoted commas, embedded newlines and CanadaBuys fields",()=>{
 const csv=[
  '"title-titre-eng","referenceNumber-numeroReference","solicitationNumber-numeroSollicitation","tenderClosingDate-appelOffresDateCloture","tenderStatus-appelOffresStatut-eng","noticeURL-avisURL-eng"',
  '"Repair, maintenance and supply","REF-1","SOL-1","2027-01-04T13:00:00","Open","https://canadabuys.canada.ca/en/tender-opportunities/tender-notice/REF-1"',
  '"A title with a newline\ncontinued","REF-2","SOL-2","2026-12-01T13:00:00","Closed","https://evil.example/notice"'
 ].join("\r\n");
 const parsed=parseCanadaBuysCsv(csv);assertEquals(parsed.records.length,2);
 assertEquals(parsed.records[0].title,"Repair, maintenance and supply");
 assertEquals(parsed.records[1].title,"A title with a newline\ncontinued");
 assertEquals(parsed.records[0].url,"https://canadabuys.canada.ca/en/tender-opportunities/tender-notice/REF-1");
 assertEquals(parsed.records[1].url,null);
});
Deno.test("parses tender closing timestamps as documented UTC-0500",()=>{
 assertEquals(parseCanadaBuysDeadline("2027-01-04T13:00:00"),"2027-01-04T18:00:00.000Z");
 assertEquals(parseCanadaBuysDeadline("2027-01-04"),null);
 assertEquals(parseCanadaBuysDeadline("not-a-date"),null);
 assertEquals(parseCanadaBuysDeadline(""),null);
});
Deno.test("requires matching reference and normalized title",()=>{
 const records=[{referenceNumber:"REF-1",solicitationNumber:"SOL-1",title:"Café repair & maintenance",deadline:"2027-01-04T13:00:00",status:"Open",published:"2026-11-26",url:"https://canadabuys.canada.ca/en/tender-opportunities/tender-notice/REF-1"}];
 const existing=[
  {id:"1",source_record_id:"REF-1",title:"Cafe repair & maintenance"},
  {id:"2",source_record_id:"REF-2",title:"Cafe repair & maintenance"},
  {id:"3",source_record_id:"REF-1",title:"Different opportunity"}
 ];
 const result=reconcileExistingRecords(existing,records,Date.parse("2026-12-23T00:00:00Z"));
 assertEquals(result.matches.length,1);assertEquals(result.matches[0].opportunity_id,"1");assertEquals(result.matches[0].is_open,true);
 assertEquals(result.matches[0].notice_url,"https://canadabuys.canada.ca/en/tender-opportunities/tender-notice/REF-1");
 assertEquals(result.unmatched,1);assertEquals(result.titleMismatches,1);
});
Deno.test("expired, explicitly closed and cancelled notices are verified not open",()=>{
 const records=[
  {referenceNumber:"A",solicitationNumber:"",title:"Expired",deadline:"2026-12-01T13:00:00",status:"Open",published:"",url:null},
  {referenceNumber:"B",solicitationNumber:"",title:"Cancelled",deadline:"2027-01-04T13:00:00",status:"Cancelled",published:"",url:null},
  {referenceNumber:"C",solicitationNumber:"",title:"Closed",deadline:"",status:"Closed",published:"",url:null}
 ];
 const existing=records.map((r,i)=>({id:String(i),source_record_id:r.referenceNumber,title:r.title}));
 const result=reconcileExistingRecords(existing,records,Date.parse("2026-12-23T00:00:00Z"));
 assertEquals(result.matches.map(x=>x.is_open),[false,false,false]);
});
Deno.test("missing or malformed closing date and unknown status remain unverified",()=>{
 const records=[
  {referenceNumber:"A",solicitationNumber:"",title:"No closing date",deadline:"",status:"Open",published:"",url:null},
  {referenceNumber:"B",solicitationNumber:"",title:"Malformed date",deadline:"not-a-date",status:"Open",published:"",url:null},
  {referenceNumber:"C",solicitationNumber:"",title:"Unknown status",deadline:"2027-01-04T13:00:00",status:"Under review",published:"",url:null}
 ];
 const existing=records.map((r,i)=>({id:String(i),source_record_id:r.referenceNumber,title:r.title}));
 const result=reconcileExistingRecords(existing,records,Date.parse("2026-12-23T00:00:00Z"));
 assertEquals(result.matches.map(x=>x.is_open),[null,null,null]);
});

Deno.test("rejects deceptive, credential-bearing and non-HTTPS CanadaBuys notice URLs",()=>{
 const urls=["http://canadabuys.canada.ca/notice","https://canadabuys.canada.ca.evil.example/notice","https://evil.example@canadabuys.canada.ca/notice","https://canadabuys.canada.ca@evil.example/notice","https://evil.example/notice","https://canadabuys.canada.ca:444/notice","https://canadabuys.canada.ca/"];
 for(const url of urls){
  const csv=['"title","referenceNumber","tenderStatus","noticeURL"','"Notice","REF-1","Open","'+url+'"'].join("\n");
  assertEquals(parseCanadaBuysCsv(csv).records[0].url,null,url);
 }
});
