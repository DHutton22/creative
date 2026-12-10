export type Obligation = {id:string;template_id:string;machine_id:string;occurrence_key:string;due_at:string;status:'outstanding'|'completed_on_time'|'completed_late'|'excluded'|'resolved';completed_at:string|null};
export function summarize(rows:Obligation[],now=new Date()) {
 const required=rows.filter(x=>x.status!=='excluded');
 const due=required.filter(x=>Date.parse(x.due_at)<=now.getTime());
 const onTime=due.filter(x=>x.status==='completed_on_time').length;
 const late=due.filter(x=>x.status==='completed_late').length;
 const percent=(n:number,d:number)=>d?Math.round(n/d*100):null;
 return {required:required.length,due:due.length,onTime,late,overdue:due.filter(x=>x.status==='outstanding').length,excluded:rows.length-required.length,resolved:due.filter(x=>x.status==='resolved').length,upcoming:required.length-due.length,onTimePercent:percent(onTime,due.length),completionPercent:percent(onTime+late,due.length)};
}
