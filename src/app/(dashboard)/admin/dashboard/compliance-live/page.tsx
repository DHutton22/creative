'use client';
import {useEffect,useMemo,useState} from 'react';
import {mapDashboardRows,summarize,type Obligation} from '@/lib/checklist-compliance/dashboard-records';
export default function ComplianceLivePage(){
 const [rows,setRows]=useState<Obligation[]>([]);const [message,setMessage]=useState('Loading compliance data...');
 const [machine,setMachine]=useState('All');
 useEffect(()=>{let active=true;fetch('/api/admin/compliance-obligations',{cache:'no-store',credentials:'same-origin'}).then(async r=>{
  if(!r.ok)throw new Error(r.status===503?'Compliance database connection not enabled':r.status===403?'Not authorised':'Unable to load compliance data');
  const json=await r.json();if(!Array.isArray(json.rows))throw new Error('Invalid API response');
  const mappedRows=mapDashboardRows(json.rows);
  if(active){setRows(mappedRows);setMessage('');}
 }).catch(e=>{if(active)setMessage(e.message)});return()=>{active=false};},[]);
 const machines=['All',...Array.from(new Set(rows.map(x=>x.machine_id)))];
 const filtered=useMemo(()=>rows.filter(x=>machine==='All'||x.machine_id===machine),[rows,machine]);
 const stats=summarize(filtered);
 return <main style={{padding:24,maxWidth:1100,margin:'auto'}}><h1>Checklist Compliance</h1><p>Protected, read-only reporting. Counts are based on required occurrences, including checks never started.</p>
 {message?<p role="status">{message}</p>:<><label>Machine <select value={machine} onChange={e=>setMachine(e.target.value)}>{machines.map(x=><option key={x}>{x}</option>)}</select></label>
 <div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(160px,1fr))',gap:12,margin:'18px 0'}}>{Object.entries(stats).map(([key,value])=><div key={key} style={{border:'1px solid #ddd',borderRadius:8,padding:16}}><strong>{key}</strong><p>{value===null?'N/A':value}</p></div>)}</div>
 <div style={{overflowX:'auto'}}><table style={{width:'100%',textAlign:'left'}}><thead><tr><th>Template</th><th>Machine</th><th>Occurrence</th><th>Due</th><th>Status</th></tr></thead><tbody>{filtered.map(x=><tr key={x.id}><td>{x.template_id}</td><td>{x.machine_id}</td><td>{x.occurrence_key}</td><td>{new Intl.DateTimeFormat('en-GB',{timeZone:'Europe/London',dateStyle:'medium',timeStyle:'short'}).format(new Date(x.due_at))}</td><td>{x.status}</td></tr>)}</tbody></table></div>
 </>}</main>;
}
