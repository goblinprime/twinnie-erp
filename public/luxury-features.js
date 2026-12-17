(function(){
"use strict";
window.__TWINIE_EXTENSIONS__ = function(ctx){
 const Views=ctx.Views,Store=ctx.Store,ORDER=ctx.ORDER,metrics=ctx.metrics,fmt=ctx.fmt,esc=ctx.esc,uid=ctx.uid,day=ctx.day,tbl=ctx.tbl,head=ctx.head,toast=ctx.toast,$=ctx.$;
 if(window.__twinieLuxuryLoaded)return;window.__twinieLuxuryLoaded=true;
 /* Associate optional customer selected on the sale form with the saved sale. */
 const saleRender=Views.sell.render.bind(Views.sell);
 Views.sell.render=function(){
  const html=saleRender();
  const opts=(Store.state.customers||[]).map(c=>'<option value="'+esc(c.id)+'">'+esc(c.name)+(c.phone?' · '+esc(c.phone):'')+'</option>').join('');
  return html.replace('<div class="total">','<div><label for="saleCustomer">Mteja (hiari)</label><select id="saleCustomer"><option value="">Mteja wa kawaida</option>'+opts+'</select></div><div class="total">');
 };
 document.addEventListener('click',function(e){if(e.target&&e.target.closest&&e.target.closest('#saleBtn')){const el=$('#saleCustomer');window.__twinieCustomerId=el?el.value:''}},true);
 /* Wrap remote loading so optional JSON collections are always present before next render. */
 const oldLoad=Store.loadRemote.bind(Store);
 Store.loadRemote=async function(){await oldLoad();if(Store.state){Store.state.customers=Array.isArray(Store.state.customers)?Store.state.customers:[];Store.state.expenses=Array.isArray(Store.state.expenses)?Store.state.expenses:[];Store.state.activity=Array.isArray(Store.state.activity)?Store.state.activity:[]}};
 /* Enrich existing sale records with customer details without changing existing sales. */
 const customerPage=function(){
  const s=Store.state,rows=(s.customers||[]).map(c=>{const sales=s.sales.filter(x=>x.customerId===c.id);return '<tr><td>'+esc(c.name)+'</td><td>'+esc(c.phone||'—')+'</td><td class="n">'+sales.length+'</td><td class="n">'+fmt(sales.reduce((a,x)=>a+(+x.total||0),0))+'</td></tr>'}).join('');
  return head('Daftari la wateja','Hifadhi wateja na ufuatilie manunuzi yao.')+'<div class="panel pad"><form id="customerForm" class="inline-form"><div><label for="customerName">Jina la mteja</label><input id="customerName" maxlength="90" required></div><div><label for="customerPhone">Namba ya simu (hiari)</label><input id="customerPhone" type="tel" maxlength="30"></div><div class="full"><button class="btn" type="submit">Hifadhi mteja</button></div></form></div><div class="panel">'+tbl(['Mteja','Simu','Manunuzi','Jumla (TZS)'],rows,['','','n','n'])+'</div>';
 };
 Views.customers={t:'Wateja',roles:['owner'],render:customerPage,bind:function(){
  $('#customerForm').onsubmit=async function(e){e.preventDefault();if(Store.readOnlyPreview)return toast('Preview mode ni read-only.');const name=$('#customerName').value.trim(),phone=$('#customerPhone').value.trim();if(!name)return;Store.state.customers.push({id:'c'+uid(),name,phone,createdAt:new Date().toISOString()});try{await Store.save();toast('Mteja amehifadhiwa.');location.hash='#customers'}catch(err){toast('Imeshindikana kuhifadhi: '+err.message)}};
 }};
 Views.expenses={t:'Matumizi',roles:['owner'],render:function(){
  const s=Store.state,all=s.expenses||[],rows=all.slice().reverse().map(x=>'<tr><td>'+esc(x.date)+'</td><td>'+esc(x.category)+'</td><td>'+esc(x.note||'—')+'</td><td class="n">'+fmt(+x.amount||0)+'</td></tr>').join('');
  return head('Matumizi ya biashara','Rekodi gharama ili kuona faida halisi.')+'<div class="panel pad"><form id="expenseForm" class="inline-form"><div><label for="expenseCategory">Aina ya matumizi</label><select id="expenseCategory"><option>Kodi</option><option>Usafiri</option><option>Chakula</option><option>Mishahara</option><option>Umeme / maji</option><option>Vifungashio</option><option>Mengineyo</option></select></div><div><label for="expenseAmount">Kiasi (TZS)</label><input id="expenseAmount" type="number" min="1" required></div><div><label for="expenseDate">Tarehe</label><input id="expenseDate" type="date" value="'+day(0)+'" required></div><div><label for="expenseNote">Maelezo (hiari)</label><input id="expenseNote" maxlength="160"></div><div class="full"><button class="btn" type="submit">Hifadhi matumizi</button></div></form></div><div class="panel pad"><b>Jumla ya matumizi: '+fmt(all.reduce((a,x)=>a+(+x.amount||0),0))+'</b></div><div class="panel">'+tbl(['Tarehe','Aina','Maelezo','Kiasi (TZS)'],rows,['','','','n'])+'</div>';
 },bind:function(){
  $('#expenseForm').onsubmit=async function(e){e.preventDefault();if(Store.readOnlyPreview)return toast('Preview mode ni read-only.');const amount=+$('#expenseAmount').value;if(!(amount>0))return toast('Weka kiasi sahihi.');Store.state.expenses=Store.state.expenses||[];Store.state.expenses.push({id:'e'+uid(),date:$('#expenseDate').value,category:$('#expenseCategory').value,amount,note:$('#expenseNote').value.trim(),createdBy:Store.user.id});try{await Store.save();toast('Matumizi yamehifadhiwa.');location.hash='#expenses'}catch(err){toast('Imeshindikana kuhifadhi: '+err.message)}};
 }};
 Views.catalog={t:'Bidhaa',roles:['owner'],render:function(){
  const rows=Store.state.items.map(i=>'<tr><td>'+esc(i.name)+'</td><td><input aria-label="Aina ya '+esc(i.name)+'" data-item="'+esc(i.id)+'" data-field="category" value="'+esc(i.category||'')+'" placeholder="Category"></td><td><input aria-label="Size ya '+esc(i.name)+'" data-item="'+esc(i.id)+'" data-field="sizes" value="'+esc(i.sizes||'')+'" placeholder="S, M, L"></td><td><input aria-label="Rangi ya '+esc(i.name)+'" data-item="'+esc(i.id)+'" data-field="colors" value="'+esc(i.colors||'')+'" placeholder="Rangi"></td></tr>').join('');
  return head('Bidhaa na makundi','Ongeza maelezo ya bidhaa bila kubadilisha stock au bei zake.')+'<div class="panel">'+tbl(['Bidhaa','Category','Size','Rangi'],rows)+'</div><button class="btn" id="saveCatalog">Hifadhi maelezo ya bidhaa</button><p class="note">Picha za bidhaa zitaunganishwa baada ya kuthibitisha bucket ya Supabase Storage.</p>';
 },bind:function(){
  $('#saveCatalog').onclick=async function(){if(Store.readOnlyPreview)return toast('Preview mode ni read-only.');document.querySelectorAll('[data-item][data-field]').forEach(el=>{const item=Store.state.items.find(x=>x.id===el.dataset.item);if(item)item[el.dataset.field]=el.value.trim()});try{await Store.save();toast('Maelezo ya bidhaa yamehifadhiwa.')}catch(err){toast('Imeshindikana: '+err.message)}};
 }};
 Views.receipts={t:'Risiti',roles:['owner','cashier'],render:function(){
  const rows=Store.state.sales.slice().reverse().map(x=>'<tr><td>'+esc(x.date)+'</td><td>'+esc(x.name)+'</td><td>'+esc(x.customerName||'Mteja wa kawaida')+'</td><td class="n">'+fmt(x.total)+'</td><td><button type="button" class="action-link" data-receipt="'+esc(x.id)+'">Fungua risiti</button></td></tr>').join('');
  return head('Risiti za mauzo','Fungua, chapisha au hifadhi risiti kama PDF.')+'<div class="panel">'+tbl(['Tarehe','Bidhaa','Mteja','Jumla','Risiti'],rows,['','','','n',''])+'</div>';
 }};
 Views.activity={t:'Shughuli',roles:['owner'],render:function(){
  const sales=Store.state.sales.map(x=>({date:x.date,kind:'Mauzo',detail:x.name+' · '+(x.customerName||'Mteja wa kawaida'),amount:x.total,who:x.sellerId||'—'}));
  const buys=Store.state.restocks.map(x=>({date:x.date,kind:'Kupokea mzigo',detail:x.name,amount:x.total,who:'—'}));
  const rows=sales.concat(buys).sort((a,b)=>String(b.date).localeCompare(String(a.date))).map(x=>'<tr><td>'+esc(x.date)+'</td><td>'+esc(x.kind)+'</td><td>'+esc(x.detail)+'</td><td>'+esc(x.who)+'</td><td class="n">'+fmt(x.amount||0)+'</td></tr>').join('');
  return head('Historia ya shughuli','Fuatilia mauzo na upokeaji wa mizigo.')+'<div class="panel">'+tbl(['Tarehe','Shughuli','Maelezo','User ID','Kiasi'],rows,['','','','','n'])+'</div><p class="note">User ID inaonyesha akaunti iliyorekodi mauzo pale taarifa hiyo ilipohifadhiwa.</p>';
 }};
 Views.reports={t:'Ripoti',roles:['owner'],render:function(){
  const s=Store.state,month=new Date().toISOString().slice(0,7),sales=s.sales.filter(x=>(x.date||'').slice(0,7)===month),expenses=(s.expenses||[]).filter(x=>(x.date||'').slice(0,7)===month),income=sales.reduce((a,x)=>a+(+x.total||0),0),cogs=sales.reduce((a,x)=>a+(+x.cost||0),0),spend=expenses.reduce((a,x)=>a+(+x.amount||0),0),m=metrics();
  const rows=sales.slice().reverse().map(x=>'<tr><td>'+esc(x.date)+'</td><td>'+esc(x.name)+'</td><td>'+esc(x.customerName||'Mteja wa kawaida')+'</td><td class="n">'+fmt(x.total)+'</td><td class="n">'+fmt(x.cost||0)+'</td></tr>').join('');
  return head('Ripoti za biashara','Muhtasari wa mwezi huu na utendaji wa biashara.')+'<div class="feature-grid"><div class="feature-card"><h3>Mauzo ya mwezi</h3><div class="big">'+fmt(income)+'</div></div><div class="feature-card"><h3>Gharama ya bidhaa</h3><div class="big">'+fmt(cogs)+'</div></div><div class="feature-card"><h3>Matumizi ya biashara</h3><div class="big">'+fmt(spend)+'</div></div><div class="feature-card"><h3>Faida halisi ya mwezi</h3><div class="big">'+fmt(income-cogs-spend)+'</div></div></div><div class="panel pad no-print" style="margin-top:16px"><div class="settings-actions"><button class="btn alt" id="exportCsv">Pakua ripoti (CSV / Excel)</button><button class="btn alt" id="printReport">Chapisha / Hifadhi PDF</button></div><p class="note">CSV hufunguka kwenye Excel. Kwenye print chagua Save as PDF.</p></div><div class="panel"><h2>Mauzo ya mwezi</h2>'+tbl(['Tarehe','Bidhaa','Mteja','Mauzo','Gharama'],rows,['','','','n','n'])+'</div><div class="panel"><h2>Muhtasari wa jumla</h2><div class="rr"><div><span>Faida ghafi</span></div><b>'+fmt(m.profit)+'</b></div><div class="rr"><div><span>Matumizi yote</span></div><b>'+fmt(m.expenses||0)+'</b></div><div class="rr"><div><span>Faida halisi</span></div><b>'+fmt((m.profit||0)-(m.expenses||0))+'</b></div></div>';
 },bind:function(){
  $('#exportCsv').onclick=function(){const lines=[['Tarehe','Bidhaa','Mteja','Aina','Idadi','Mauzo TZS','Gharama TZS'],...Store.state.sales.map(x=>[x.date,x.name,x.customerName||'Mteja wa kawaida',x.type,x.qty,x.total,x.cost||0]),[],['MATUMIZI'],['Tarehe','Aina','Maelezo','Kiasi TZS'],...(Store.state.expenses||[]).map(x=>[x.date,x.category,x.note||'',x.amount])];const csv='\ufeff'+lines.map(r=>r.map(v=>'"'+String(v==null?'':v).replace(/"/g,'""')+'"').join(',')).join('\r\n');const a=document.createElement('a'),u=URL.createObjectURL(new Blob([csv],{type:'text/csv;charset=utf-8'}));a.href=u;a.download='twinie-ripoti.csv';a.click();URL.revokeObjectURL(u)};
  $('#printReport').onclick=function(){window.print()};
 }};
 function openReceipt(id){
  const x=Store.state.sales.find(v=>v.id===id);if(!x)return;
  const w=window.open('','_blank','width=420,height=680');if(!w){toast('Ruhusu popup ili kufungua risiti.');return}
  const html='<!doctype html><html><head><meta charset="utf-8"><title>Risiti Twinie</title><style>body{font:14px Arial;padding:24px;color:#34262b}h1{color:#702c42;margin:0}.r{display:flex;justify-content:space-between;padding:8px 0}hr{border:0;border-top:1px dashed #b9a99a;margin:18px 0}.total{font-size:20px;font-weight:bold}</style></head><body><h1>TWINIE</h1><p>Mtumba Store · Risiti ya mauzo</p><hr><div class="r"><span>Tarehe</span><b>'+esc(x.date)+'</b></div><div class="r"><span>Bidhaa</span><b>'+esc(x.name)+'</b></div><div class="r"><span>Aina</span><b>'+esc(x.type)+'</b></div><div class="r"><span>Idadi</span><b>'+esc(x.qty)+'</b></div><div class="r"><span>Mteja</span><b>'+esc(x.customerName||'Mteja wa kawaida')+'</b></div><div class="r"><span>Bei</span><b>'+fmt(x.price)+'</b></div><hr><div class="r total"><span>Jumla</span><b>'+fmt(x.total)+'</b></div><hr><p style="text-align:center">Asante kwa kununua Twinie ♥</p><script>window.onload=function(){window.print()}<\/script></body></html>';
  w.document.open();w.document.write(html);w.document.close();
 }
 document.addEventListener('click',function(e){const b=e.target.closest('[data-receipt]');if(b)openReceipt(b.getAttribute('data-receipt'))});
 const previewMode=location.hostname.endsWith('.vercel.app')&&location.hostname!=='twinnie-orpin.vercel.app';
 Store.readOnlyPreview=previewMode;
 if(previewMode){Object.keys(Views).forEach(function(k){const render=Views[k].render;if(typeof render==='function')Views[k].render=function(){return '<div class="preview-banner">PREVIEW ONLY · READ-ONLY · Data za production hazibadilishwi</div>'+render.call(this)}})}
 /* Dashboard adds transparent business metrics; existing cards and charts remain. */
 const homeRender=Views.home.render.bind(Views.home);
 Views.home.render=function(){const base=homeRender();const m=metrics();return base+'<div class="feature-grid" style="margin-bottom:16px"><div class="feature-card"><h3>Matumizi yaliyorekodiwa</h3><div class="big">'+fmt(m.expenses||0)+'</div><div class="note">Gharama za biashara</div></div><div class="feature-card"><h3>Faida halisi</h3><div class="big">'+fmt((m.profit||0)-(m.expenses||0))+'</div><div class="note">Baada ya matumizi</div></div></div>'};
 ORDER.push('catalog','customers','expenses','receipts','reports','activity');
};
})();