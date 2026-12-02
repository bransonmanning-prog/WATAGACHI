(()=>{
  const baseRenderMrp=renderMrp;
  const escMrp=value=>String(value??'').replace(/[&<>"']/g,ch=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[ch]));
  const horizonWeeks=()=>Number(document.querySelector('#mrpHorizon')?.value||4);
  const locations=()=>Array.isArray(data.locations)&&data.locations.length?data.locations:[{id:'SLC',name:'Salt Lake City'}];
  const locationName=id=>locations().find(x=>x.id===id)?.name||id||'Unassigned';
  const parentRank=p=>({'P40':0,'P32':1,'P24':2,'P14':3,'PGG':4,'SIP':5}[p?.baseProductId||p?.id]??20);
  const activeParents=()=>data.products.filter(p=>!p.colorTemplate&&p.active!==false).slice().sort((a,b)=>parentRank(a)-parentRank(b)||String(a.baseProductId||a.id).localeCompare(String(b.baseProductId||b.id))||String(a.variantColor||'').localeCompare(String(b.variantColor||'')));
  const parentName=p=>p?.variantColor?`${p.name} · ${p.variantColorLabel||p.variantColor}`:(p?.name||'Unknown product');
  const daysBetween=(a,b)=>Math.floor((new Date((b||today())+'T12:00:00')-new Date((a||today())+'T12:00:00'))/86400000);
  const periodIndex=(date,horizon)=>{const delta=daysBetween(today(),date||today());return delta<0?0:Math.min(horizon,1+Math.floor(delta/7));};
  const periodStart=index=>index===0?today():addDays(today(),(index-1)*7);
  const periodLabel=index=>index===0?'Now / overdue':`Week ${index} · ${fmtDate(periodStart(index))}`;

  function totalOnHand(itemId,item,locationId){
    const rows=(data.inventory||[]).filter(row=>row.itemId===itemId&&(!locationId||row.locationId===locationId));
    if(rows.length)return rows.reduce((sum,row)=>sum+Number(row.onHand||0),0);
    return locationId==='SLC'||!locationId?Number(item?.onhand??item?.onHand??0):0;
  }
  function scheduledSupply(itemId,item,horizon,locationId){
    const buckets=Array(horizon+1).fill(0),events=[];let total=0;const endDate=addDays(today(),horizon*7);
    for(const po of data.purchaseOrders||[]){
      if(!['Order Sent','Partially Received'].includes(po.status))continue;
      for(const line of po.lines||[]){
        if(line.itemId!==itemId||(locationId&&(line.locationId||'SLC')!==locationId))continue;
        const qty=Math.max(0,Number(line.qtyOrdered||0)-Number(line.qtyReceived||0)-Number(line.qtyCancelled||0));if(!qty)continue;
        const date=line.expectedDate||po.expectedDate||item?.poDue||today();if(String(date)>String(endDate))continue;buckets[periodIndex(date,horizon)]+=qty;events.push({date,qty,source:'purchase order'});total+=qty;
      }
    }
    // Legacy aggregate open-PO values have no location detail, so keep them at the main DC.
    const hasDetailedPo=(data.purchaseOrders||[]).some(po=>['Order Sent','Partially Received'].includes(po.status)&&(po.lines||[]).some(line=>line.itemId===itemId));
    if(item&&locationId==='SLC'&&!hasDetailedPo&&Number(item.openpo||0)>0){const extra=Number(item.openpo),date=item.poDue||today();if(String(date)<=String(endDate)){buckets[periodIndex(date,horizon)]+=extra;events.push({date,qty:extra,source:'legacy open PO'});total+=extra;}}
    for(const work of data.productionOrders||[]){
      if(work.status!=='Issued'||(work.product||work.itemId)!==itemId||(locationId&&(work.locationId||'SLC')!==locationId))continue;
      const qty=Math.max(0,Number(work.qtyStarted||work.qty||0)-Number(work.qtyGood||0)-Number(work.qtyScrap||0));if(!qty)continue;
      const date=work.expectedDate||work.dueDate||today();if(String(date)>String(endDate))continue;buckets[periodIndex(date,horizon)]+=qty;events.push({date,qty,source:'work in progress'});total+=qty;
    }
    return{buckets,events:events.sort((a,b)=>String(a.date).localeCompare(String(b.date))),total};
  }
  function planItem(itemId,item,kind,grossEvents,horizon,locationId,initialReserved=0){
    const lead=kind==='parent'?Math.max(0,Number(item.leadDays||0)):Math.max(0,Number(item.lead||0));
    const lot=Math.max(1,Math.ceil(Number(item.orderMultiple||1))),events=(grossEvents||[]).filter(e=>Number(e.qty)>0).map(e=>({date:e.date||today(),qty:Number(e.qty)})).sort((a,b)=>String(a.date).localeCompare(String(b.date))),gross=Array(horizon+1).fill(0),byWeek=Array.from({length:horizon+1},()=>[]);
    for(const event of events){const i=periodIndex(event.date,horizon);gross[i]+=event.qty;byWeek[i].push(event);}
    const physical=totalOnHand(itemId,item,locationId),futureReserved=Math.min(physical,Math.max(0,Number(initialReserved)||0)),openingAvailable=Math.max(0,physical-futureReserved),supply=scheduledSupply(itemId,item,horizon,locationId);
    const projected=[],net=[],plannedReceipts=[],plannedReleases=Array.from({length:horizon+1},()=>[]);let available=openingAvailable,supplyIndex=0;
    for(let i=0;i<=horizon;i++){
      let shortageTotal=0,plannedTotal=0;
      for(const demand of byWeek[i]){
        while(supplyIndex<supply.events.length&&String(supply.events[supplyIndex].date)<=String(demand.date)){available+=supply.events[supplyIndex].qty;supplyIndex++;}
        const shortage=Math.max(0,demand.qty-available),planned=shortage?Math.ceil(shortage/lot)*lot:0;shortageTotal+=shortage;plannedTotal+=planned;
        if(planned){const needDate=demand.date,releaseDate=addDays(needDate,-lead),releaseIndex=periodIndex(releaseDate,horizon);plannedReleases[releaseIndex].push({qty:planned,date:releaseDate,receiptDate:needDate});available+=planned;}
        available-=demand.qty;
      }
      while(supplyIndex<supply.events.length&&periodIndex(supply.events[supplyIndex].date,horizon)===i){available+=supply.events[supplyIndex].qty;supplyIndex++;}
      net.push(shortageTotal);plannedReceipts.push(plannedTotal);projected.push(available);
    }
    return{itemId,item,kind,locationId,lead,lot,beginning:physical,futureReserved,openingAvailable,scheduled:supply.buckets,scheduledTotal:supply.total,gross,grossEvents:events,projected,net,plannedReceipts,plannedReleases,totalGross:gross.reduce((a,b)=>a+Number(b||0),0),totalNet:net.reduce((a,b)=>a+Number(b||0),0),totalPlanned:plannedReceipts.reduce((a,b)=>a+Number(b||0),0)};
  }
  function calculateExplosion(calc){
    const h=calc.horizon||horizonWeeks(),locs=locations(),parents=[];
    for(const p of activeParents()){for(const loc of locs){const gross=[];for(const order of calc.orders||[])if(order.product===p.id&&(order.locationId||'SLC')===loc.id)gross.push({date:order.date,qty:Number(order.qty||0)});const futureReserved=(calc.allOrders||[]).filter(o=>o.product===p.id&&(o.locationId||'SLC')===loc.id&&!calc.orders.includes(o)&&String(o.date||today())>String(calc.horizonEnd||today())).reduce((n,o)=>n+Number(o.qty||0),0);parents.push(planItem(p.id,p,'parent',gross,h,loc.id,futureReserved));}}
    const componentGross=new Map(data.components.flatMap(c=>locs.map(loc=>[`${c.id}|${loc.id}`,[]])));
    const drivers=new Map();
    for(const plan of parents)for(const releases of plan.plannedReleases)for(const release of releases){
      const driverKey=`${plan.locationId}|${plan.itemId}`;
      for(const[componentId,perParent]of Object.entries(plan.item.bom||{})){
        const arr=componentGross.get(`${componentId}|${plan.locationId}`);if(arr)arr.push({date:release.date,qty:release.qty*Number(perParent||0)});
        const key=`${componentId}|${plan.locationId}`;drivers.set(key,drivers.get(key)||new Map());drivers.get(key).set(driverKey,(drivers.get(key).get(driverKey)||0)+release.qty);
      }
    }
    const components=data.components.flatMap(c=>locs.map(loc=>{const plan=planItem(c.id,c,'component',componentGross.get(`${c.id}|${loc.id}`)||[],h,loc.id);plan.drivers=drivers.get(`${c.id}|${loc.id}`)||new Map();return plan;}));
    return{h,parents,components};
  }
  function timelineTable(plan,h){
    const heads=Array.from({length:h+1},(_,i)=>`<th class="${i===0?'timeline-now':''}">${escMrp(periodLabel(i))}</th>`).join('');
    const cell=(value,i,kind='qty')=>kind==='release'?((plan.plannedReleases[i]||[]).map(entry=>`<span class="timeline-qty">${entry.qty}</span><span class="timeline-date">Release ${escMrp(fmtDate(entry.date))}${entry.date<today()?' · overdue':''}</span>`).join('')||'—'):(Number(value||0)?`<span class="timeline-qty">${Number(value)}</span>`:'—');
    const row=(label,values,kind='qty',className='')=>`<tr class="${className}"><td>${label}</td><td>${kind==='projected'?`<span class="timeline-qty">${plan.openingAvailable}</span>${plan.futureReserved?`<span class="timeline-date">${plan.beginning} on hand · ${plan.futureReserved} held for later orders</span>`:''}`:'—'}</td>${values.map((v,i)=>`<td class="${i===0?'timeline-now':''}">${cell(v,i,kind)}</td>`).join('')}</tr>`;
    return`<div class="mrp-timeline-wrap"><table class="mrp-timeline"><thead><tr><th>MRP calculation row</th><th>Beginning<br>on hand</th>${heads}</tr></thead><tbody>${row('Gross requirements',plan.gross)}${row('Scheduled receipts',plan.scheduled)}${row('Projected on hand',plan.projected,'qty','projected-row')}${row('Net requirements',plan.net)}${row('Planned order receipts',plan.plannedReceipts)}${row('Planned order releases',plan.plannedReleases,'release')}</tbody></table></div>`;
  }
  function settingFields(plan){
    const leadField=plan.kind==='parent'?'leadDays':'lead',leadValue=plan.item[leadField];
    return`<div class="mrp-settings"><label>Lead time (days)<input type="number" min="0" step="1" data-mrp-setting="${leadField}" data-mrp-kind="${plan.kind}" data-mrp-id="${escMrp(plan.itemId)}" value="${leadValue==null?'':Number(leadValue)}" placeholder="${plan.kind==='parent'?'Set':'0'}" aria-label="${escMrp(plan.item.name)} lead time in days"></label><label>Order multiple<input type="number" min="1" step="1" data-mrp-setting="orderMultiple" data-mrp-kind="${plan.kind}" data-mrp-id="${escMrp(plan.itemId)}" value="${plan.item.orderMultiple==null?1:Number(plan.item.orderMultiple)}" aria-label="${escMrp(plan.item.name)} order multiple"></label></div>`;
  }
  const sumPlans=(plans,field)=>plans.reduce((n,p)=>n+Number(p[field]||0),0);
  function renderExplosion(calc){
    const host=document.querySelector('#mrpExplosion');if(!host)return{parents:[],components:[]};
    const result=calculateExplosion(calc),demandByParent=new Map(),demandByLocation=new Map();
    for(const order of calc.orders||[]){const loc=order.locationId||'SLC',key=`${order.product}|${loc}`;demandByParent.set(order.product,(demandByParent.get(order.product)||0)+Number(order.qty||0));demandByLocation.set(key,(demandByLocation.get(key)||0)+Number(order.qty||0));}
    const parentHtml=activeParents().map(p=>{const plans=result.parents.filter(x=>x.itemId===p.id),demand=demandByParent.get(p.id)||0,first=plans.find(x=>(demandByLocation.get(`${p.id}|${x.locationId}`)||0)>0),children=Object.entries(p.bom||{}).filter(([,qty])=>Number(qty)>0);return`<details class="mrp-parent-block" ${first?'open':''}><summary><span class="mrp-summary-main"><strong>${escMrp(parentName(p))}</strong><span>Parent item · ${escMrp(p.sku||'')} · ${demand} open-order units · ${children.length} BOM components</span></span><span class="mrp-summary-stats"><span>On hand <b>${sumPlans(plans,'beginning')}</b></span><span>Held for later <b>${sumPlans(plans,'futureReserved')}</b></span><span>Build need <b>${sumPlans(plans,'totalNet')}</b></span></span></summary>${settingFields(plans[0])}<p class="explosion-help">Level 0 · order demand and available parent stock are evaluated at each order’s fulfillment location. Planned build releases create level 1 component demand at that same location.</p>${plans.map(plan=>`<details class="mrp-location-block" ${demandByLocation.get(`${p.id}|${plan.locationId}`)?'open':''}><summary>${escMrp(locationName(plan.locationId))} · ${demandByLocation.get(`${p.id}|${plan.locationId}`)||0} demand · ${plan.beginning} on hand · ${plan.totalNet} net build</summary>${timelineTable(plan,result.h)}</details>`).join('')}<div class="explosion-help">BOM: ${children.map(([id,qty])=>`${Number(qty)} × ${escMrp(data.components.find(c=>c.id===id)?.name||id)}`).join(' · ')||'No child components configured'}</div></details>`;}).join('');
    const componentHtml=data.components.map(c=>{const plans=result.components.filter(x=>x.itemId===c.id),parents=activeParents().filter(parent=>Number(parent.bom?.[c.id]||0)>0).map(parentName);return`<details class="mrp-component-block"><summary><span class="mrp-summary-main"><strong>${escMrp(c.name)}</strong><span>Child component · ${escMrp(c.sku||'')} · Required by ${escMrp(parents.join(', ')||'no current BOM')}</span></span><span class="mrp-summary-stats"><span>Need <b>${sumPlans(plans,'totalGross')}</b></span><span>On hand <b>${sumPlans(plans,'beginning')}</b></span><span>Open PO <b>${sumPlans(plans,'scheduledTotal')}</b></span><span>Net order <b>${sumPlans(plans,'totalPlanned')}</b></span></span></summary>${settingFields(plans[0])}<p class="explosion-help">Level 1 · supply is netted only against demand at the same fulfillment location.</p>${plans.map(plan=>`<details class="mrp-location-block"><summary>${escMrp(locationName(plan.locationId))} · need ${plan.totalGross} · on hand ${plan.beginning} · open PO ${plan.scheduledTotal} · net order ${plan.totalPlanned}</summary>${timelineTable(plan,result.h)}</details>`).join('')}</details>`;}).join('');
    const parentsWithDemand=activeParents().filter(p=>(demandByParent.get(p.id)||0)>0).length;
    host.innerHTML=`<h3 class="explosion-heading">Parent items · Level 0 (${parentsWithDemand} with demand)</h3>${parentHtml||'<div class="empty">No parent items are configured.</div>'}<h3 class="explosion-heading">Child supply by location · Level 1</h3>${componentHtml||'<div class="empty">No child components are configured.</div>'}`;
    return result;
  }
  function firstNeed(plan){return plan.plannedReleases.flat().map(e=>e.receiptDate).filter(Boolean).sort()[0]||(plan.grossEvents||[]).map(e=>e.date).filter(Boolean).sort()[0]||'';}
  function firstOrderBy(plan){return plan.plannedReleases.flat().sort((a,b)=>a.date.localeCompare(b.date))[0]?.date||'';}
  function committedMrpQty(itemId,locationId){return(data.purchaseOrders||[]).filter(po=>po.source==='mrp_action'&&['Order Sent','Partially Received'].includes(po.status)).reduce((sum,po)=>sum+(po.lines||[]).filter(line=>line.itemId===itemId&&(line.locationId||'SLC')===locationId).reduce((qty,line)=>qty+Math.max(0,Number(line.qtyOrdered||0)-Number(line.qtyReceived||0)-Number(line.qtyCancelled||0)),0),0);}
  // The time-phased plan can flag a shortage before a late PO arrives. Do not
  // offer another buy when on-hand plus all scheduled receipts already cover
  // the total horizon demand; surface that timing risk in the queue instead.
  const actionableQty=plan=>{const uncovered=Math.max(0,Number(plan.totalGross||0)-Number(plan.openingAvailable||0)-Number(plan.scheduledTotal||0));return uncovered?Math.min(Number(plan.totalPlanned||0),Math.ceil(uncovered/Math.max(1,Number(plan.lot)||1))*Math.max(1,Number(plan.lot)||1)):0;};
  window.watagachiMrpActionableQty=(itemId,locationId)=>{const plan=calculateExplosion(mrpCalc()).components.find(p=>p.itemId===itemId&&p.locationId===locationId);return plan?actionableQty(plan):NaN;};
  function renderComponentSummary(result){
    const host=document.querySelector('#mrpTable');if(!host)return;
    const bodyGroups=new Map(),rows=[];
    for(const c of data.components){if(c.baseBodyId&&c.variantColor){if(!bodyGroups.has(c.baseBodyId))bodyGroups.set(c.baseBodyId,[]);bodyGroups.get(c.baseBodyId).push(c);continue;}rows.push({kind:'item',component:c,plans:result.components.filter(p=>p.itemId===c.id)});}
    for(const [baseId,components] of bodyGroups)rows.push({kind:'body',id:baseId,name:components[0].name.replace(/\s+—\s+.*$/,''),components:components.slice().sort((a,b)=>String(a.variantColor||'').localeCompare(String(b.variantColor||'')))});
    const bodyOrder={'shell40':0,'shell32':1,'shell24':2,'shell14':3};rows.sort((a,b)=>{const aBody=a.kind==='body',bBody=b.kind==='body';if(aBody&&bBody)return(bodyOrder[a.id]??20)-(bodyOrder[b.id]??20);if(aBody!==bBody)return aBody?-1:1;return data.components.indexOf(a.component)-data.components.indexOf(b.component);});
    const summaryCells=plans=>{const need=plans.map(firstNeed).filter(Boolean).sort()[0]||'',by=plans.map(firstOrderBy).filter(Boolean).sort()[0]||'',suggested=plans.filter(p=>actionableQty(p)>0).map(p=>`${escMrp(locationName(p.locationId))}: ${actionableQty(p)}`).join('<br>')||'—';return{demand:sumPlans(plans,'totalGross'),onhand:sumPlans(plans,'beginning'),receipts:sumPlans(plans,'scheduledTotal'),net:sumPlans(plans.map(p=>({...p,totalPlanned:actionableQty(p)})),'totalPlanned'),suggested,lead:Math.max(0,...plans.map(p=>Number(p.item.lead)||0)),need,by};};
    const renderPlain=(c,plans)=>{const s=summaryCells(plans);return`<tr><td><strong>${escMrp(c.name)}</strong><div class="small-muted">${escMrp(c.sku||'')}</div></td><td>${s.demand}</td><td>${s.onhand}</td><td>${s.receipts}</td><td><strong>${s.net||'—'}</strong></td><td><strong>${s.suggested}</strong></td><td>${s.lead} days</td><td>${s.by?`<span class="pill ${s.by<today()?'red':'yellow'}">${fmtDate(s.by)}</span>`:'—'}${s.need?`<div class="small-muted">Need ${fmtDate(s.need)}</div>`:''}</td></tr>`;};
    const renderBody=g=>{const allPlans=g.components.flatMap(c=>result.components.filter(p=>p.itemId===c.id)),s=summaryCells(allPlans),details=g.components.map(c=>{const v=summaryCells(result.components.filter(p=>p.itemId===c.id));return`<tr><td><strong>${escMrp(c.variantColorLabel||c.variantColor)}</strong><div class="small-muted">${escMrp(c.sku||'')}</div></td><td>${v.demand}</td><td>${v.onhand}</td><td>${v.receipts}</td><td><strong>${v.net||'—'}</strong></td><td>${v.suggested}</td></tr>`;}).join('');return`<tr><td><strong>${escMrp(g.name)}</strong><div class="small-muted">${escMrp(g.id.replace('shell',''))} oz · ${g.components.length} color variants</div><details class="mrp-color-detail"><summary>Color details</summary><table class="table"><thead><tr><th>Color</th><th>Demand</th><th>On hand</th><th>Open PO</th><th>New order qty</th><th>Suggested by location</th></tr></thead><tbody>${details}</tbody></table></details></td><td>${s.demand}</td><td>${s.onhand}</td><td>${s.receipts}</td><td><strong>${s.net||'—'}</strong></td><td><strong>${s.suggested}</strong></td><td>${s.lead} days</td><td>${s.by?`<span class="pill ${s.by<today()?'red':'yellow'}">${fmtDate(s.by)}</span>`:'—'}${s.need?`<div class="small-muted">Need ${fmtDate(s.need)}</div>`:''}</td></tr>`;};
    host.innerHTML=`<table class="table"><thead><tr><th>Component</th><th>Qty for open demand</th><th>Beginning on hand</th><th>Scheduled receipts / open PO</th><th>New quantity to order</th><th>Suggested order qty by location</th><th>Lead time</th><th>Order by</th></tr></thead><tbody>${rows.map(r=>r.kind==='body'?renderBody(r):renderPlain(r.component,r.plans)).join('')}</tbody></table>`;
  }
  function renderDemandTable(calc){
    const host=document.querySelector('#ordersList');if(!host)return;
    const orders=(calc.orders||[]).slice().sort((a,b)=>String(a.date).localeCompare(String(b.date)));
    host.innerHTML=orders.length?`<div class="table-wrap"><table class="table mrp-demand-table"><thead><tr><th>Order</th><th>Customer</th><th>Requested date</th><th>Parent product</th><th>Quantity</th><th>Location</th><th>Status</th></tr></thead><tbody>${orders.map(o=>`<tr><td><strong>${escMrp(o.ref||'Sales order')}</strong></td><td>${escMrp(o.customer||'Customer')}</td><td>${fmtDate(o.date)}</td><td>${escMrp(parentName(product(o.product)))}</td><td><strong>${Number(o.qty||0)}</strong></td><td>${escMrp(locationName(o.locationId||'SLC'))}</td><td><span class="pill ${o.planningOnly||o.status==='Order Placed'?'yellow':'blue'}">${o.planningOnly?'Planning only':escMrp(o.status||'Confirmed')}</span></td></tr>`).join('')}</tbody></table></div>`:'<div class="empty">No open customer orders in this planning window.</div>';
  }
  function chooseSupplier(plan,need){
    const candidates=(data.suppliers||[]).map(s=>{const unitCost=Number(window.watagachiSupplierQuote?.(s.id,plan.itemId)??data.supplierItemQuotes?.[s.id]?.[plan.itemId]),leadDays=Math.max(0,Number(window.watagachiSupplierItemLeadDays?.(s.id,plan.itemId)??s.leadDays??plan.lead)||0),eta=addDays(today(),leadDays);return{s,unitCost,leadDays,eta};}).filter(x=>Number.isFinite(x.unitCost)&&x.unitCost>0);
    if(!candidates.length)return null;
    const onTime=candidates.filter(x=>!need||x.eta<=need).sort((a,b)=>a.unitCost-b.unitCost||a.leadDays-b.leadDays||a.s.name.localeCompare(b.s.name));
    if(onTime.length)return{...onTime[0],reason:'Lowest quoted price that meets the need date'};
    candidates.sort((a,b)=>a.eta.localeCompare(b.eta)||a.unitCost-b.unitCost||a.s.name.localeCompare(b.s.name));return{...candidates[0],reason:'Fastest quoted option; all suppliers miss the need date'};
  }
  function renderActionQueue(result){
    const host=document.querySelector('#actionTable');if(!host)return;
    const action=result.components.filter(p=>actionableQty(p)>0).sort((a,b)=>firstOrderBy(a).localeCompare(firstOrderBy(b)));
    const supplierFor={shell40:'SUP-SM',shell32:'SUP-SM',shell24:'SUP-SM',shell14:'SUP-SM',shell:'SUP-SM',lid:'SUP-BP',sensor:'SUP-NC',base:'SUP-MO',seal:'SUP-AS',straw:'SUP-CC',strawSensor:'SUP-NC'};
    const renderRow=p=>{
      const suggested=actionableQty(p),need=firstNeed(p),by=firstOrderBy(p),choice=chooseSupplier(p,need),fallback=data.suppliers.find(s=>s.id===supplierFor[p.itemId])||data.suppliers[0],supplier=choice?.s||fallback,unitCost=choice?.unitCost??Number(p.item.cost||0),leadDays=choice?.leadDays??Number(window.watagachiSupplierItemLeadDays?.(supplier?.id,p.itemId)??supplier?.leadDays??p.lead),eta=choice?.eta||'',supplierOrderBy=need?addDays(need,-leadDays):by;
      const parentText=[...p.drivers].map(([key,qty])=>{const parentId=key.split('|').at(-1);return`${parentName(product(parentId))||parentId} (${qty} builds)`;}).join(', '),committed=committedMrpQty(p.itemId,p.locationId),lateByNeed=Boolean(need&&eta&&eta>need),status=lateByNeed?'Supplier ETA after need date':supplierOrderBy&&supplierOrderBy<today()?'Past due':'Ready to order',statusClass=lateByNeed||supplierOrderBy&&supplierOrderBy<today()?'red':'yellow',reason=choice?.reason||(supplier?'Supplier quote unavailable; estimated at item cost':'Add a supplier quote');
      return`<tr><td class="mrp-action-item"><strong>${escMrp(p.item.name)}</strong><div class="small-muted">${escMrp(p.item.sku||'')} · ${escMrp(locationName(p.locationId))} · suggested ${suggested} units</div><div class="mrp-action-reason">${p.totalGross} required; ${suggested} new units after ${p.beginning} on hand + ${p.scheduledTotal} scheduled receipts${committed?` · ${committed} already on an MRP PO`:''}${parentText?` · builds for ${escMrp(parentText)}`:''}</div></td><td>${escMrp(supplier?.name||'Supplier not set')}<div class="small-muted">${leadDays} days quoted · ETA ${eta?fmtDate(eta):'—'} · ${money2(unitCost)}/unit</div><div class="small-muted">${escMrp(reason)}</div></td><td>${need?fmtDate(need):'—'}</td><td><strong>${supplierOrderBy?fmtDate(supplierOrderBy):'—'}</strong></td><td>${money2(suggested*unitCost)}</td><td><span class="pill ${statusClass}">${status}</span></td><td><button type="button" class="btn primary mrp-create-po" aria-label="Create purchase order for ${suggested} ${escMrp(p.item.name)} at ${escMrp(locationName(p.locationId))} from ${escMrp(supplier?.name||'selected supplier')}" data-component="${escMrp(p.itemId)}" data-location="${escMrp(p.locationId)}" data-qty="${suggested}" data-supplier="${escMrp(supplier?.id||'')}" data-unit-cost="${unitCost}" data-lead-days="${leadDays}">Create PO</button></td></tr>`;
    };
    const regular=action.filter(p=>!p.item.baseBodyId||!p.item.variantColor),bodies=new Map();for(const plan of action.filter(p=>p.item.baseBodyId&&p.item.variantColor)){const key=plan.item.baseBodyId;if(!bodies.has(key))bodies.set(key,[]);bodies.get(key).push(plan);}
    const sizeOrder={'shell40':0,'shell32':1,'shell24':2,'shell14':3};
    const grouped=[...bodies].sort((a,b)=>(sizeOrder[a[0]]??20)-(sizeOrder[b[0]]??20)).map(([id,plans])=>{const name=plans[0].item.name.replace(/\s+—\s+.*$/,''),quantity=plans.reduce((n,p)=>n+actionableQty(p),0),spend=plans.reduce((n,p)=>{const choice=chooseSupplier(p,firstNeed(p));return n+actionableQty(p)*Number(choice?.unitCost??p.item.cost??0)},0);return`<tr class="mrp-body-action-group"><td colspan="7"><details><summary><strong>${escMrp(name)}</strong><span class="pill blue">${quantity} units suggested</span><span class="small-muted">${plans.length} color/location recommendations · ${money2(spend)} estimated</span></summary><div class="table-wrap"><table class="table mrp-action-table"><thead><tr><th>Suggested order</th><th>Recommended supplier · lead time</th><th>Need by</th><th>Order by</th><th>Est. spend</th><th>Status</th><th>Action</th></tr></thead><tbody>${plans.map(renderRow).join('')}</tbody></table></div></details></td></tr>`;}).join('');
    const timeRisk=result.components.some(p=>Number(p.totalPlanned||0)>0&&actionableQty(p)===0);
    const header='<table class="table mrp-action-table"><thead><tr><th>Suggested order</th><th>Recommended supplier · lead time</th><th>Need by</th><th>Order by</th><th>Est. spend</th><th>Status</th><th>Action</th></tr></thead><tbody>'+regular.map(renderRow).join('')+grouped+'</tbody></table>';
    host.innerHTML=action.length?header:timeRisk?'<div class="empty">On-hand stock and open purchase orders cover total demand for this window, so there are no additional POs to create. The time-phased explosion may still show shortages before late receipts arrive; review those receipts or contact the supplier to expedite.</div>':'<div class="empty">All child components are covered at each fulfillment location for this planning window.</div>';
  }
  function refreshMrpView(){
    const calc=mrpCalc(),result=renderExplosion(calc);renderComponentSummary(result);renderDemandTable(calc);renderActionQueue(result);
    const needed=new Set(result.components.filter(p=>actionableQty(p)>0).map(p=>p.itemId)).size,unitCount=(calc.orders||[]).reduce((n,o)=>n+Number(o.qty||0),0),heroActions=document.querySelector('#heroActions'),kpiBuy=document.querySelector('#kpiBuy'),heroDemand=document.querySelector('#heroDemand'),kpiUnits=document.querySelector('#kpiUnits');
    if(heroActions)heroActions.textContent=`${needed} components`;if(kpiBuy)kpiBuy.textContent=String(needed);if(heroDemand)heroDemand.textContent=`${unitCount} units`;if(kpiUnits)kpiUnits.textContent=String(unitCount);
  }
  renderOrders=()=>renderDemandTable(mrpCalc());
  renderMrp=()=>{baseRenderMrp();refreshMrpView();};
  document.querySelector('#mrpExplosion')?.addEventListener('change',event=>{
    const input=event.target.closest('[data-mrp-setting]');if(!input)return;
    const item=input.dataset.mrpKind==='parent'?data.products.find(p=>p.id===input.dataset.mrpId):data.components.find(c=>c.id===input.dataset.mrpId);if(!item)return;
    const field=input.dataset.mrpSetting,value=Number(input.value);if(!Number.isFinite(value)||value<0){input.value=field==='orderMultiple'?String(item.orderMultiple||1):String(item[field]||0);return;}
    item[field]=field==='orderMultiple'?Math.max(1,Math.ceil(value)):value;save();renderAll();toast(`${item.name} MRP setting saved.`);
  });
  document.querySelector('#actionTable')?.addEventListener('click',event=>{const button=event.target.closest('.mrp-create-po');if(!button)return;const componentId=button.dataset.component,qty=Number(button.dataset.qty);if(!componentId||qty<1)return;document.dispatchEvent(new CustomEvent('watagachi:mrp-create-po',{detail:{componentId,qty,locationId:button.dataset.location,supplierId:button.dataset.supplier,unitCost:Number(button.dataset.unitCost),leadDays:Number(button.dataset.leadDays)}}));});
  renderMrp();
})();
