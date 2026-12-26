import { init } from './engine/index.js'
import { loadWasm } from './wasm-payload.js'
import { createRewardedFlow } from './rewarded.js'
import { renderBoard, renderPad } from './boards.js'
import { loadPrivateH5Test } from './h5-test.js'

const $ = id => document.getElementById(id)
let saveKey = 'logiverse.web.v1'
const difficultyCosts = { beginner: 1, easy: 1, medium: 1, hard: 2, expert: 3 }
let api, saved = '', model, selected = null, pencil = false, running = false, elapsed = 0, startClock = 0, busy = false
let stale = false, placementLocked = false, adID = null
let mazeGestureGeneration=0
let practiceClockAt=0
let brush=1,pieceTransforms={}
let h5Test = null, hintText = '', hintCells = []
const now = () => Date.now()/1000
const playerSeed=(crypto.getRandomValues(new BigUint64Array(1))[0]||1n).toString()
const localClock=()=>{const d=new Date();return {localHour:d.getHours(),localMinute:d.getMinutes()}}
const localDay=()=>{const d=new Date();return Date.UTC(d.getFullYear(),d.getMonth(),d.getDate())/86400000}
let dailyTier=null
// Visual vocabulary taken from native Theme.swift. Puzzle rules, IDs and
// admission remain entirely in the shared engine; these are presentation only.
const planetArt={
 sudoku:['#5c9eff','#29dbf2','▦','Planet Nine'],futoshiki:['#b37aff','#fa73d9','＜','The Inequal Moons'],
 takuzu:['#ffb34d','#ff6b4d','◐','Binary Star'],nonogram:['#ff6bad','#bf5cff','▧','Pixel Nebula'],
 latinSquare:['#42d6b8','#73c7ff','▦',"The Officers’ Ring"],magicSquare:['#fad65c','#ff9966','∑','Turtle Shell Cluster'],
 maze:['#8ce05c','#f2fa8c','↪','The Labyrinth Belt'],pegSolitaire:['#ff8073','#ffd39e','✣','Solitaire Station'],
 shapeFit:['#6bd6fa','#b8f2ff','✚','Seven Board Nebula'],sowing:['#dba866','#fadb8f','❧','The Seed Ring'],
 queens:['#eb8ffa','#fac866','♛',"The Queens’ Court"],mapColouring:['#66cc9e','#ff9e7a','◫','The Four Colour Globe'],
 knightsTour:['#9eb3ff','#dbf0ff','♞',"The Knight’s Orbit"],storehouseSowing:['#9ed166','#f2eb9e','▥','The Storehouse Isles'],
 towerOfHanoi:['#ff944d','#ffdb80','≋','The Brahma Towers'],waterJugs:['#4dc2ff','#b3ebff','◒','The Water Moons'],
 skyscrapers:['#8fa3fa','#ffbd80','▥','Skyline Station'],kropki:['#ebebf5','#9999b3','◉','The Dotted Rings'],
 jigsawSudoku:['#fa859e','#85dbcc','✚','The Jigsaw Nebula'],sumCages:['#fad65c','#db7af0','⊞','The Cage Cluster'],
 cageMath:['#75e68f','#ff9e5c','±','The Arithmetic Moons'],lightUp:['#ffdb5c','#66669e','☀','The Lantern Belt'],
 loneNumbers:['#80ccfa','#f08fb3','⠿','The Lone Stars'],slidingTiles:['#66d9d1','#4d99db','▦','The Sliding Mosaic']
}
const art=(id)=>planetArt[id]??['#9e92cd','#686290','✦','']
const node=(tag,cls,text)=>{const el=document.createElement(tag);if(cls)el.className=cls;if(text!=null)el.textContent=text;return el}
function planetDot(id){const [a,b,glyph]=art(id);const el=node('span','planet-dot',glyph);el.style.setProperty('--planet-a',a);el.style.setProperty('--planet-b',b);el.setAttribute('aria-hidden','true');return el}
function cardPlanet(button,id,label,subtitle=''){button.replaceChildren(planetDot(id),node('span','planet-label',label));if(subtitle)button.append(node('small','planet-subtitle',subtitle));return button}
let levelArtID=0
function levelEmblem(level){
 const ns='http://www.w3.org/2000/svg',make=(tag,attributes={},parent)=>{
   const el=document.createElementNS(ns,tag);for(const [k,v] of Object.entries(attributes))el.setAttribute(k,String(v));if(parent)parent.append(el);return el
 }
 const svg=make('svg',{viewBox:'-50 -50 100 100',class:'level-emblem','aria-hidden':'true',focusable:'false'})
 const defs=make('defs',{},svg),uid='level-emblem-'+(++levelArtID)
 const gradient=(name,stops)=>{
   const id=uid+'-'+name,g=make('radialGradient',{id},defs)
   stops.forEach(([color,offset,opacity=1])=>make('stop',{offset,'stop-color':color,'stop-opacity':opacity},g));return 'url(#'+id+')'
 }
 const circle=(x,y,r,fill,parent=svg)=>make('circle',{cx:x,cy:y,r,fill},parent)
 const path=(d,fill,parent=svg)=>make('path',{d,fill},parent)
 const point=(a,r)=>[Math.cos(a)*r,Math.sin(a)*r]
 switch(level){
 case 'beginner':{
   circle(0,0,49,gradient('halo',[['#c0ccff','0%',.32],['#c0ccff','100%',0]]))
   circle(0,0,39,'#4d547f')
   const clip=make('clipPath',{id:uid+'-moon'},defs);circle(0,0,39,'#fff',clip)
   const g=make('g',{'clip-path':'url(#'+uid+'-moon)'},svg)
   circle(-9,1,42,gradient('face',[['#ffffff','0%'],['#c2c9eb','100%']]),g)
   circle(22,-10,34,'#4f587d',g)
   for(const [x,y,r] of [[-26,-6,5.5],[-20,18,7.5],[-4,30,4.5],[-31,11,3]])circle(x,y,r,'#a0a6d1',g)
   for(const [x,y,r] of [[12,-15,6.5],[22,6,4],[2,-1,3.5]])circle(x,y,r,'#353c60',g)
   break
 }
 case 'easy':{
   circle(0,0,49,gradient('halo',[['#ffb34d','0%',.55],['#ffb34d','100%',0]]))
   let rays=''
   for(let i=0;i<12;i++){const a=i*Math.PI/6;rays+='M'+point(a-.13,30).join(',')+'L'+point(a,i%2?43:49).join(',')+'L'+point(a+.13,30).join(',')+'Z'}
   path(rays,'#ffc752');circle(0,0,31,gradient('face',[['#fff8c7','0%'],['#ffda6b','55%'],['#ff9f38','100%']]))
   break
 }
 case 'medium':{
   circle(0,0,49,gradient('halo',[['#8cbfff','0%',.7],['#8cbfff','100%',0]]))
   for(let i=0;i<8;i++){const a=i*Math.PI/4;path('M'+point(a,i%2?34:49).join(',')+'L'+point(a+Math.PI/2,i%2?5:6.5).join(',')+'L'+point(a-Math.PI/2,i%2?5:6.5).join(',')+'Z',i%2?'#b3d9ff':'#e0f2ff')}
   circle(0,0,22,gradient('face',[['#fff','0%'],['#dbf0ff','50%'],['#619eff','100%']]))
   break
 }
 case 'hard':{
   const g=make('g',{transform:'rotate(-24) scale(1 .7)'},svg)
   circle(0,0,49,gradient('halo',[['#4de6d9','0%',.5],['#33a6bf','60%',.3],['#33a6bf','100%',0]]),g)
   const armFill=gradient('arm',[['#fff2cc','0%'],['#8cf2e0','35%'],['#299ec7','100%']])
   for(const start of [0,Math.PI]){
     const outer=[],inner=[]
     for(let i=0;i<=40;i++){const t=i/40,r=(.14+.76*t)*50,a=start+3.7*Math.pow(t,.8),half=(.125*Math.sin(Math.PI*Math.min(1,.12+t*.88))+.006)*50;outer.push(point(a,r+half));inner.push(point(a,r-half))}
     path('M'+[...outer,...inner.reverse()].map(v=>v.join(',')).join('L')+'Z',armFill,g)
   }
   circle(0,0,17,gradient('core',[['#fff9e5','0%'],['#ffeab3','45%',.95],['#ffeab3','100%',0]]),g)
   for(const [x,y,r] of [[-35,-25,1.75],[31,31,2],[10,-39,1.5],[-17,37,1.5]])circle(x,y,r,'#fff')
   break
 }
 default:{
   circle(0,0,49,gradient('halo',[['#cc59e6','0%',.5],['#cc59e6','100%',0]]))
   circle(0,0,42,gradient('field',[['#4d1f75','0%'],['#210f4d','60%'],['#0d0824','100%']]))
   const islands=[[-20,-20,15,29,.5,'#ff9ebf'],[16,-23,12,-34,.55,'#8cdbff'],[23,7,14,69,.5,'#ffd17f'],[-3,1,18,-20,.55,'#d999ff'],[-26,13,11,11,.8,'#80f2d9'],[5,27,13.5,-26,.45,'#ff99e6']]
   islands.forEach(([x,y,r,turn,squash,color],i)=>{
     const g=make('g',{transform:'translate('+x+' '+y+') rotate('+turn+') scale(1 '+squash+')'},svg)
     circle(0,0,r,gradient('island'+i,[['#fff','0%'],[color,'22%',.95],[color,'60%',.5],[color,'100%',0]]),g)
   })
   for(const [x,y] of [[-1,-31],[7,-11],[31,-11],[-15,30],[-35,-4],[20,23],[-11,15]])circle(x,y,1.3,'#fff')
   make('circle',{cx:0,cy:0,r:42,fill:'none',stroke:'#ad85f2','stroke-width':3},svg)
 }
 }
 return svg
}
let quickDifficulty='beginner'
const difficultyNames={beginner:'Lunar',easy:'Solar',medium:'Stellar',hard:'Galactic',expert:'Cosmic'}
function planetButton(k){
 const b=card('',k.name+' planet',()=>selectQuickGame(k.id));b.className='shelf-planet';b.dataset.kind=k.id
 return cardPlanet(b,k.id,k.name,art(k.id)[3])
}
function renderShelf(){
 const shelf=$('planetShelf'),plain=model.catalog.filter(k=>!k.branded)
 $('catalogCount').textContent='All '+model.catalog.length+' puzzles'
 $('catalogCount').disabled=stale||busy
 if(shelf.childElementCount===plain.length){
  for(const b of shelf.children)b.disabled=stale||busy
 }else shelf.replaceChildren(...plain.map(planetButton))
}
function selectQuickGame(kind){
 if(stale||busy||!model||model.size&&!model.completed)return
 if($('freePlayDialog').open)$('freePlayDialog').close()
 // The engine determines the selected puzzle's unlocked levels.
 if(!command('view',{kind}))return
 quickDifficulty='beginner';$('quickError').textContent=''
 renderQuickGame();$('quickGameDialog').showModal()
}
function renderQuickGame(){
 if(!model)return
 const k=model.catalog.find(item=>item.id===model.kind)
 if(!k)return
 $('quickPlanet').replaceChildren(planetDot(k.id));$('quickGameTitle').textContent=k.name
 $('quickSubtitle').textContent=art(k.id)[3];$('quickCredit').textContent=k.credit??''
 $('quickRules').replaceChildren(...(model.rules??[]).map(rule=>node('li','',rule)))
 const saved=model.resume.filter(r=>r.id.startsWith('explore|'+k.id+'-'))
 $('quickSaved').replaceChildren(...saved.map(r=>card('Resume '+r.difficulty,'Resume '+r.difficulty,()=>{
  if(command('resume',{resumeID:r.id}))$('quickGameDialog').close()
 })))
 $('quickSaved').hidden=!saved.length
 const ids=Object.keys(difficultyNames)
 $('quickLevels').replaceChildren(...ids.map((id,i)=>{
  const locked=!model.unlocked.includes(id)
  const b=card('',difficultyNames[id],()=>startQuickGame(id),locked)
  b.className='quick-level';b.dataset.difficulty=id;b.setAttribute('aria-description',locked?'Clear '+difficultyNames[ids[i-1]]+' first':difficultyCosts[id]+' Photon'+(difficultyCosts[id]>1?'s':'')+' for a new puzzle')
  b.append(levelEmblem(id),node('strong','quick-name',difficultyNames[id]),node('span','quick-cost',locked?'🔒 Clear '+difficultyNames[ids[i-1]]:'☀ '+difficultyCosts[id]))
  return b
 }))
}
function startQuickGame(id){
 if(stale||busy||!model.unlocked.includes(id))return
 quickDifficulty=id
 const random=crypto.getRandomValues(new BigUint64Array(1))[0].toString()
 const seed=new URLSearchParams(location.search).get('seed')??random
 if(command('start',{seed,kind:model.kind,difficulty:id})){
  $('quickGameDialog').close();if(!localStorage.getItem(rulesSeenKey()))showRules()
 }else $('quickError').textContent=$('status').textContent
}
$('catalogCount').onclick=()=>{
 if(!model||stale||busy)return
 $('freePlayGrid').replaceChildren(...model.catalog.filter(k=>!k.branded).map(planetButton))
 const named=model.catalog.filter(k=>k.branded)
 $('namedGrid').replaceChildren(...named.map(planetButton));$('namedGrid').hidden=!named.length;$('namedHeading').hidden=!named.length
 $('freePlayDialog').showModal()
}
$('freePlayClose').onclick=()=>$('freePlayDialog').close()
$('quickGameClose').onclick=()=>$('quickGameDialog').close()
function showArchive(){
 if(stale||busy||!model)return
 if(model.mode!=='today'&&!command('viewMode',{mode:'today'}))return
 if(!model.daily)return
 $('archiveDialog').showModal()
}
$('profileArchive').onclick=showArchive
$('archiveClose').onclick=()=>$('archiveDialog').close()
$('archiveView').onclick=()=>{
 dailyTier=null
 if(command('viewDay',{day:dateNumber($('dailyDay').value)}))$('archiveDialog').close()
}
function renderWallet(){
 $('walletOpen').disabled=stale||busy
 $('walletBalance').textContent=model.core+'/'+model.capacity
 $('walletReserve').textContent=model.vault
 $('chargeRing').style.setProperty('--charge',Math.min(1,model.core/model.capacity)*100+'%')
 if(model.nextRefill==null){$('nextRefill').textContent='Full';$('nextRefillLabel').hidden=true}
}
function openWallet(){
 if(!model||stale||busy)return
 persistPaused();render();$('walletControls').append($('walletActions'));$('walletDialog').showModal()
}
$('walletOpen').onclick=openWallet;$('profileWallet').onclick=openWallet
$('walletClose').onclick=()=>$('walletDialog').close()
$('walletDialog').addEventListener('close',()=>{$('gameBottomControls').append($('walletActions'));renderHUD()})

const dateNumber=s=>Math.floor(Date.parse(s+'T00:00:00Z')/86400000)
const region=(()=>{try{return new Intl.Locale(navigator.language).maximize().region}catch{return undefined}})()
function seconds() { return elapsed + (running ? (performance.now()-startClock)/1000 : 0) }
function stop() { elapsed=seconds(); running=false }
function resume() { if (!running) { startClock=performance.now(); running=true } }
function status(message) { $('status').textContent=message }
function updateRefill(){
 if(!model)return
 const indicator=$('notchPill')
 const balance='Core '+model.core+' of '+model.capacity
 if(model.nextRefill==null){
  indicator.dataset.refilling='false';indicator.style.removeProperty('--refill-progress')
  $('nextRefill').textContent='Full';$('walletOpen').setAttribute('aria-description',balance+'; full')
  return
 }
 const seconds=Math.max(0,model.nextRefill-now())
 const minutes=Math.ceil(seconds/60)
 const interval=model.refillInterval
 indicator.dataset.refilling=String(Number.isFinite(interval)&&interval>0)
 // Exact bank time rather than balance/rounded minutes; no refill credit is
 // rendered until the shared engine acknowledges it.
 if(Number.isFinite(interval)&&interval>0)indicator.style.setProperty('--refill-progress',Math.min(100,Math.max(0,(1-seconds/interval)*100))+'%')
 else indicator.style.removeProperty('--refill-progress')
 $('nextRefillLabel').hidden=false;$('nextRefill').textContent=minutes+'m'
 $('walletOpen').setAttribute('aria-description',balance+'; next Photon in '+minutes+' minute'+(minutes===1?'':'s'))
}
function updateClock() { updateRefill(); const practice=model?.mode==='practice'&&model.size; const duration=practice?model.elapsed+(model.completed?0:Math.max(0,now()-practiceClockAt)):seconds(); const n=Math.floor(duration+(model?.undoPenalty??0)); $('clock').textContent=`${Math.floor(n/60)}:${String(n%60).padStart(2,'0')}` }
function cost() { return model?.size && !model.completed ? 1 : difficultyCosts[model?.mode==='today'?dailyTier:quickDifficulty] ?? 1 }
function eligible() { return !!model && model.core+model.vault<cost() }
function command(type, extra={}, paint=true) {
  if (!api || stale) return false
  try {
    if ((localStorage.getItem(saveKey)??'') !== saved) {
      stale=true; stop(); render(); status('Another tab changed your save. Reload to continue.'); return false
    }
    const commandTime=now()
    const result=JSON.parse(api.sudokuCommand(saved, JSON.stringify({type,...extra,region,today:localDay(),playerSeed,...localClock(),elapsed:seconds()}), commandTime))
    if (!result.save || typeof result.core!=='number') throw Error('Saved game or engine is invalid. Existing save retained.')
    if (result.mazeNoOp) return false // No board or timer write for an unchanged Maze action.
    localStorage.setItem(saveKey,result.save)
    const previous=model
    if (previous?.puzzleID!==result.puzzleID || previous?.mode!==result.mode ||
        ['start','startDaily','startPack','startPractice','abandonPractice','restart','resume','leave','viewMode','mazeStroke','mazeTap','mazeDraw','mazeRemove','undo','fix'].includes(type)) {
      mazeGestureGeneration++;cancelMazeStroke()
    }
    const oldSample=practiceClockAt
    saved=result.save; model=result; practiceClockAt=commandTime
    const boardClosed=previous?.mode==='practice'&&previous?.size&&!result.size
    if(boardClosed){stop();elapsed=0;selected=null;hintText='';hintCells=[]}
    // Idle refreshes must update the actual menu and parked links, not just
    // the wallet HUD. UTC day boundaries also release weekday slots.
    const backgroundRefresh=!paint&&['view','tick'].includes(type)
    const parkedExpired=backgroundRefresh&&previous?.resume.some(r=>r.id.startsWith('practice|')&&!result.resume.some(next=>next.id===r.id))
    const oldDay=Math.floor(oldSample/86400),newDay=Math.floor(commandTime/86400)
    const practiceDayChanged=backgroundRefresh&&previous?.practice&&result.practice&&oldDay!==newDay
    const weekChanged=practiceDayChanged&&Math.floor((oldDay+3)/7)!==Math.floor((newDay+3)/7)
    const moved=previous?.puzzleID===result.puzzleID&&(previous?.entries?.some((v,i)=>v!==result.entries[i]) || JSON.stringify(previous?.mazeEdges)!==JSON.stringify(result.mazeEdges))
    if(!result.error&&moved&&model.haptics&&typeof navigator.vibrate==='function'&&['set','paint','move','undo','mazeStroke','mazeDraw','mazeTap','mazeRemove'].includes(type)){
      const strength=['beginner','easy','medium','hard','expert'].indexOf(model.difficulty)+1
      navigator.vibrate(result.completed?[12,20,16+strength*4,30,20+strength*9]:8)
    }
    if (!result.error && type==='hint') { hintText=result.hint??''; hintCells=result.hintCells??[] }
    if (!result.error && ['start','startDaily','startPack','startPractice','abandonPractice','restart','resume','leave','viewMode','set','note','paint','move','undo','check','fix','mazeStroke','mazeDraw','mazeTap','mazeRemove'].includes(type)) {hintText='';hintCells=[]}
    if (['start','startDaily','startPack','startPractice','abandonPractice','restart','resume','leave','viewMode'].includes(type)&&!result.error) { stop(); elapsed=result.elapsed; selected=null; pencil=false; brush=1; pieceTransforms={} }
    if(type==='startPractice'&&!result.error&&result.started&&!result.completed)resume()
    if (result.completed) { stop(); elapsed=result.elapsed }
    if (paint||boardClosed||parkedExpired||practiceDayChanged) {
      status(result.error??(parkedExpired||weekChanged?'This practice week ended. Start a puzzle from the new week.':result.completed?'Puzzle solved!':''))
      render()
    }
    else renderHUD()
    return !result.error
  } catch(e) { status(String(e.message??e)); return false }
}
function renderHUD() {
  if (!model) return
  if(model.mode==='practice'&&!(model.size&&!model.completed)&&practiceZone!==Intl.DateTimeFormat().resolvedOptions().timeZone+'/'+new Date().getTimezoneOffset())renderPractice()
  updateLeagueDeadline()
  $('streakButton').textContent=`🔥 ${model.streak}`;$('streakButton').disabled=stale||busy
  updateRefill()
  $('core').textContent=`${model.core}/${model.capacity}`; $('vault').textContent=`Vault ${model.vault}`;renderWallet()
  $('record').textContent=`Solved ${model.solved} · Best ${model.best==null?'—':Math.round(model.best)+' s'}`
  $('refill').hidden=model.vault===0||model.core>=model.capacity
  $('refill').disabled=stale||busy||$('refill').hidden
  $('ad').hidden=!eligible()||typeof h5Test!=='function'
  $('ad').disabled=stale||busy||placementLocked||$('ad').hidden
  $('walletActions').hidden=$('refill').hidden&&$('ad').hidden
  $('ad').textContent=placementLocked?'Waiting for ad to close…':'Watch a test ad · 5 Photons'
}
function toolGlyph(id,glyph,label,visibleLabel=label){
  const b=$(id);const symbol=node('span','tool-glyph',glyph);symbol.setAttribute('aria-hidden','true')
  b.replaceChildren(symbol,node('span','tool-label',visibleLabel));b.setAttribute('aria-label',label)
}
function render() {
  if (!model) return
  renderHUD()
  const root=document.documentElement
  root.dataset.reduceMotion=String(model.reducedMotion)
  if(model.themeHue!=null){
    root.style.setProperty('--accent',`hsl(${model.themeHue*360} 85% 72%)`)
    root.style.setProperty('--selected',`hsl(${model.themeHue*360} 52% 40%)`)
    root.dataset.theme=model.themeKind
  }else{root.style.removeProperty('--accent');root.style.removeProperty('--selected');delete root.dataset.theme}
  $('title').textContent=model.size&&!model.completed?model.kindName:['explore','worlds'].includes(model.mode)?'Atlas':model.mode==='today'?'Today':model.mode==='journey'?model.chapter:model.mode==='profile'?'Profile':'League practice'
  $('credit').textContent=model.catalog.find(k=>k.id===model.kind)?.credit??''
  const has=!!model.size
  const active=has&&!model.completed
  document.querySelector('main').classList.toggle('playing',active)
  document.querySelector('main').dataset.mode=model.mode
  $('shoulderTitle').textContent=''
  $('gameNavigation').hidden=!has
  document.querySelector('.cosmic-nav').hidden=active
  $('streakButton').hidden=false
  $('leagueDeadline').hidden=true
  if(model.mode==='today'&&!active)$('title').textContent='Logiverse'
  $('record').hidden=active||!has||!model.completed;$('webAbout').hidden=active||model.mode!=='profile'
  const dailyOpen=model.mode==='today'&&!active
  const exploreMode=['explore','worlds'].includes(model.mode),worldOpen=exploreMode&&!active,journeyOpen=model.mode==='journey'&&!active,practiceOpen=model.mode==='practice'&&!active
  for(const [id,mode] of [['modeExplore','explore'],['modeToday','today'],['modeJourney','journey'],['modePractice','practice'],['modeProfile','profile']]){
    $(id).disabled=stale||busy||active;$(id).hidden=active;$(id).setAttribute('aria-pressed',String(mode==='explore'?exploreMode:model.mode===mode))
  }
  $('chapterName').textContent=model.chapter
  $('leave').hidden=!has
  $('leave').disabled=stale||busy
  $('abandonPractice').hidden=!(active&&model.mode==='practice');$('abandonPractice').disabled=stale||busy
  $('freePlayPanel').hidden=!worldOpen;if(worldOpen)renderShelf()
  $('dailyPanel').hidden=!dailyOpen
  $('worldPanel').hidden=!worldOpen;$('journeyPanel').hidden=!journeyOpen;$('practicePanel').hidden=!practiceOpen
  $('profilePanel').hidden=model.mode!=='profile'||active;renderWorlds();renderJourney();renderPractice();renderProfile()
  $('savedList').hidden=active||!model.resume.length
  renderDaily()
  if($('quickGameDialog').open&&!active)renderQuickGame()
  $('savedList').replaceChildren(...model.resume.map(r=>{
    const b=document.createElement('button');b.textContent=`Resume ${r.name} · ${r.difficulty}${r.day?' · '+r.day:''}`;if(r.id.startsWith('practice|'))b.setAttribute('aria-description','Practice clock continues until completion or the week closes');b.disabled=stale||busy
    b.onclick=()=>command('resume',{resumeID:r.id});return b
  }))
  $('help').hidden=!has&&!exploreMode;$('gameArea').classList.toggle('idle',!has)
  $('restartPuzzle').hidden=!active||model.mode==='practice';$('restartPuzzle').disabled=stale||busy||!active
  for(const id of ['actions','board','pad','boardInfo']) $(id).hidden=!has
  $('clock').hidden=!has||!model.timed;$('clockRow').hidden=!has||!model.timed
  const paused=has&&model.timed&&model.started&&!running&&!model.completed
  $('pausedOverlay').hidden=!paused
  $('pausedOverlay').textContent=model.mode==='practice'?'Board hidden · clock running':'Paused'
  $('pause').hidden=!model.timed
  $('pause').disabled=stale||busy||!has||!model.started||model.completed
  $('pause').textContent=running?'Ⅱ':'▶'
  $('pause').setAttribute('aria-label',running?'Pause':'Resume')
  $('pause').setAttribute('aria-description',model.mode==='practice'?'Hides the board. The practice clock continues.':'')
  for (const id of ['undo','erase','notes','hint','check']) $(id).disabled=stale||busy||!has||model.completed||paused||(id==='undo'&&!model.canUndo)
  $('notes').hidden=!model.usesNumberPad
  $('erase').hidden=!model.usesNumberPad
  $('check').hidden=!has||model.mode==='practice';$('hint').hidden=!has||model.mode==='practice'
  for(const id of ['rotatePiece','flipPiece']){$(id).hidden=model.kind!=='shapeFit'||!has;$(id).disabled=stale||busy||paused||model.completed}
  toolGlyph('undo','↶',model.nextUndoPenalty>0?`Undo +${model.nextUndoPenalty}s`:'Undo')
  toolGlyph('erase','◇',model.erasePenalties?.[selected]>0?`Erase +${model.erasePenalties[selected]}s`:'Erase')
  toolGlyph('notes','⊘','Notes')
  $('notes').setAttribute('aria-pressed',String(pencil))
  $('hintText').textContent=hintText
  // A hint already paid for on this board opens to its rule, and shows again, for free.
  toolGlyph('hint','♧',model.hintShown?'Hint · free':'Hint · 1',model.hintShown?'free':'1')
  toolGlyph('check','✓','Check · 1','1')
  toolGlyph('rulesButton','?','How to play','')
  toolGlyph('restartPuzzle','↻','Restart puzzle','')
  $('board').setAttribute('aria-hidden',String(paused))
  $('board').setAttribute('aria-label',model.kindName+' board');$('board').dataset.difficulty=model.difficulty??'';$('board').dataset.completed=String(model.completed)
  const blocked=stale||busy||paused||model.completed
  renderBoard($('board'),model,{selected,hintCells,blocked,onCell:choose})
  renderPad($('pad'),model,{selected,brush,pencil,pieceTransforms,blocked,onValue:move,onBrush:v=>{brush=v;render()}})
  if(model.kind==='maze'&&has&&!blocked){
    const pad=$('pad'),origin=selected
    if(origin!=null){
      for(const [direction,delta,bit] of [['north',-model.size,1],['east',1,2],['south',model.size,4],['west',-1,8]]){
        const to=origin+delta
        if(!(model.layout[origin]&bit)||to<0||to>=model.size**2||(bit===2&&origin%model.size===model.size-1)||(bit===8&&origin%model.size===0))continue
        const edge={from:Math.min(origin,to),to:Math.max(origin,to)},drawn=model.mazeEdges.some(x=>x.from===edge.from&&x.to===edge.to)
        const b=document.createElement('button');b.type='button';b.textContent=(drawn?'Remove ':'Draw ')+direction+(drawn&&model.nextMazeRemovalPenalty>0?' +'+model.nextMazeRemovalPenalty+'s':'')
        b.onclick=()=>{if(mazeCommand(drawn?'mazeRemove':'mazeDraw',drawn?{mazeEdge:edge}:{cells:[origin,to]})){selected=to;render();board.querySelector(`[data-cell="${to}"]`)?.focus()}};pad.append(b)
      }
    }
  }
  $('boardInfo').textContent=[model.kind==='maze'&&model.nextMazeRemovalPenalty>0?`Remove edge +${model.nextMazeRemovalPenalty}s`:null,model.movesLeft!=null?`Moves left ${model.movesLeft}`:'',model.magicConstant!=null?`Target sum ${model.magicConstant}`:'',model.referenceSeconds!=null?`Reference ${Math.round(model.referenceSeconds)}s`:'',active&&model.mode==='practice'?'Clock runs even when the board is hidden or you leave':''].filter(Boolean).join(' · ')
  updateClock()
}
function card(text,label,action,disabled=false){
  const b=document.createElement('button');b.type='button';b.textContent=text;b.setAttribute('aria-label',label)
  b.disabled=disabled||stale||busy;b.onclick=action;return b
}
function renderLevel(level,container){
  const saved=model.resume.find(r=>r.id===`pack|${level.packID}|${level.index}`)
  const label=`Level ${level.index+1} · ${level.kind} · ${level.difficulty}`
  const b=card((saved?'Resume ': '')+label+(level.completed?' ✓':level.premiumLocked?' · Eternity (not available on web)':level.open?'':' · Locked'),label,()=>{
    if(saved){command('resume',{resumeID:saved.id});return}
    if(command('startPack',{packID:level.packID,index:level.index})&&!localStorage.getItem(rulesSeenKey()))showRules()
  },!level.open&&!saved)
  container.append(b)
}
function renderWorlds(){
  const w=model.worlds
  if($('worldPanel').hidden||!w)return
  $('worldCards').replaceChildren()
  const regionColors=['#8cbdba','#e7ac67','#d38eb6','#71b6cb','#ba99e8','#83bf95','#e7a5b8','#a0a7e3']
  for(const [index,region] of [...new Set(w.worlds.map(world=>world.region))].entries()){
    const group=w.worlds.filter(world=>world.region===region)
    const heading=node('h3','region-heading',region);heading.append(node('small','region-count',group.filter(world=>world.collection>1).length+'/'+group.length))
    $('worldCards').append(heading)
    for(const world of group){
      const b=card('',world.name,()=>{if(command('viewWorld',{packID:world.id}))$('worldDetail').scrollIntoView({block:'nearest'})})
      b.className='world-postcard';b.style.setProperty('--cover',regionColors[index%regionColors.length])
      b.setAttribute('aria-description',(world.origin||world.region)+'; '+world.solved+' of '+world.count+' puzzles solved')
      const cover=node('span','world-cover','✧');cover.setAttribute('aria-hidden','true')
      const title=node('strong','world-name',world.name),origin=node('small','world-origin',world.origin||world.region)
      const progress=node('progress','world-progress');progress.max=world.count;progress.value=world.solved
      const label=node('small','world-count',world.solved+'/'+world.count)
      b.append(cover,title,origin,progress,label);$('worldCards').append(b)
    }
  }
  $('worldDetail').hidden=!w.selected
  $('worldCycle').replaceChildren(...Array.from({length:w.cycles},(_,i)=>new Option(String(i+1),String(i))))
  $('worldCycle').value=String(w.currentCycle)
  $('worldLevels').replaceChildren()
  for(const level of w.levels)renderLevel(level,$('worldLevels'))
}
function renderJourney(){
  const j=model.journey
  if($('journeyPanel').hidden||!j)return
  $('journeyMap').replaceChildren(...j.maps.map(m=>new Option(m.name+(m.current?' · current':''),String(m.index))))
  $('journeyMap').value=String(j.selectedMap)
  const current=j.maps[j.selectedMap]
  $('journeyProgress').textContent=`${current.solved}/${current.total} sites`
  const map=$('starMap');map.replaceChildren()
  for(const system of j.systems){
    const star=document.createElement('span');star.className='star-system';star.append(node('span','system-light','✦'),node('span','system-label',system.name))
    star.style.left=100*system.x/1000+'%';star.style.top=100*system.y/1800+'%';map.append(star)
    for(const planet of system.planets){
      const label=planet.kind+` · ${planet.solved}/${planet.count}`+(planet.premiumLocked?' · premium unavailable':planet.open?'':' · locked')
      const b=card(planet.kind,label,()=>{if(command('viewJourney',{kind:planet.id,map:j.selectedMap}))$('planetDetail').scrollIntoView({block:'nearest'})})
      b.className='planet';cardPlanet(b,model.catalog.find(k=>k.name===planet.kind)?.id,planet.kind);b.style.left=100*planet.x/1000+'%';b.style.top=100*planet.y/1800+'%'
      b.setAttribute('aria-pressed',String(planet.id===j.selectedPlanet));if(planet.id===j.selectedPlanet)b.classList.add('selected')
      if(planet.id===j.suggestedPlanet&&!planet.premiumLocked&&planet.open)b.classList.add('suggested')
      if(planet.premiumLocked||!planet.open)b.classList.add('locked')
      map.append(b)
    }
  }
  $('planetDetail').hidden=!j.selectedPlanet
  $('planetTitle').textContent=j.systems.flatMap(s=>s.planets).find(p=>p.id===j.selectedPlanet)?.kind??''
  $('journeyLevels').replaceChildren()
  for(const level of j.levels)renderLevel(level,$('journeyLevels'))
  $('advanceJourney').hidden=!j.canAdvance||!current.current
  $('journeyNext').textContent=current.solved===current.total&&!j.canAdvance&&current.current&&j.nextAt!=null?`Next Cosmos ${new Date(j.nextAt*1000).toLocaleString()}`:''
  $('anomalyPanel').hidden=!j.anomaly;$('anomalyLevel').replaceChildren()
  if(j.anomaly)renderLevel(j.anomaly,$('anomalyLevel'))
  $('honors').hidden=!j.honors.length
  $('honorCards').replaceChildren(...j.honors.map(h=>{
    const el=document.createElement('div');el.className='honor';el.style.borderColor=`hsl(${h.hue*360} 70% 60%)`;el.textContent=h.name+' · '+h.origin
    if(h.equippable){const b=card(h.equipped?'Equipped':'Equip',`Equip ${h.name}`,()=>command('equipHonor',{honorID:h.id}));b.setAttribute('aria-pressed',String(h.equipped));el.append(b)}
    return el
  }))
}
// Display dates in the browser's local timezone; all occurrence IDs and
// eligibility are still supplied by the unchanged UTC engine.
// Original vector tier emblems use the same saved IDs and silhouettes as
// the native LeagueBody. Names are not used as identities.
function leagueArt(id){
  const ns='http://www.w3.org/2000/svg'
  const make=(tag,attributes={},parent)=>{const e=document.createElementNS(ns,tag);for(const [key,value] of Object.entries(attributes))e.setAttribute(key,String(value));if(parent)parent.append(e);return e}
  const svg=make('svg',{viewBox:'-50 -50 100 100','aria-hidden':'true',focusable:'false','data-league-id':id})
  const uid='league-art-'+(++levelArtID),defs=make('defs',{},svg)
  const gradient=(name,colors)=>{const g=make('radialGradient',{id:uid+name,cx:'.35',cy:'.32'},defs);colors.forEach(([color,offset,opacity=1])=>make('stop',{offset,'stop-color':color,'stop-opacity':opacity},g));return 'url(#'+uid+name+')'}
  const disc=(r,fill,cx=0,cy=0)=>make('circle',{cx,cy,r,fill},svg)
  const ring=(r,stroke,width=2)=>make('circle',{cx:0,cy:0,r,fill:'none',stroke,'stroke-width':width},svg)
  const path=(d,fill,stroke='none',width=2)=>make('path',{d,fill,stroke,'stroke-width':width,'stroke-linecap':'round'},svg)
  const ellipse=(rx,ry,stroke,width=3,rotation=-18)=>make('ellipse',{cx:0,cy:0,rx,ry,fill:'none',stroke,'stroke-width':width,transform:'rotate('+rotation+')'},svg)
  const glow=(color)=>disc(50,gradient('glow',[[color,0,.46],[color,.55,.14],[color,1,0]]))
  const ball=(color,r=24)=>disc(r,gradient('body',[['#fff',0],[color,.4],['#28234b',1]]))
  switch(id){
    case 1:path('M-31 -11 L-14 -36 15 -33 35 -9 25 22 1 37 -24 24 -37 4Z','#a59b8c');disc(8,'#756b61',-12,-12);disc(6,'#6a625d',19,5);disc(5,'#817567',-2,21);break
    case 2:glow('#72ccff');path('M22 22 Q-10 -12 -43 -37 Q-25 5 9 27Z','#82c9fbaa');disc(13,gradient('body',[['#fff',0],['#a4f0ff',.65],['#408bdb',1]]),18,21);break
    case 3:ball('#b8c2e2',31);disc(8,'#5f6589',-10,-12);disc(6,'#777d9a',13,8);disc(4,'#696c8b',-8,15);break
    case 4:glow('#86dcca');ellipse(42,15,'#c6e9cf',6);ball('#74dbbd',26);ellipse(42,15,'#e9ecc488',3);break
    case 9:glow('#ffaf65');ellipse(38,13,'#ffbc7c',6);ellipse(25,9,'#ffe0ba',4);ball('#ff9c4e',13);break
    case 10:glow('#8cc9ff');ball('#a1cfff',32);ring(39,'#b8ddff55',3);break
    case 6:glow('#ffac53');ring(28,'#ffbc7255',5);for(let n=0;n<16;n++){const a=n*Math.PI/8,r=32+(n%4)*5;path('M'+(Math.cos(a)*7)+' '+(Math.sin(a)*7)+' L'+(Math.cos(a)*r)+' '+(Math.sin(a)*r),'none','#fbab62bb',2)}ball('#ff9d5c',12);break
    case 5:glow('#f5a3df');ring(25,'#f8a7c988');ring(37,'#f8a7c944');path('M-26 -40 L10 -6 26 40 -10 6Z','#f3b9e699');ball('#db75be',10);break
    case 7:glow('#c1b0ff');path('M-5 -46 L7 -46 10 46 -8 46Z','#d7d2ff88');ellipse(37,11,'#c8b2ff',9,0);ball('#cfbaff',12);break
    case 8:glow('#f7bd70');ellipse(42,13,'#eec272',11,0);disc(24,'#08060d');ring(25,'#fff0bd',3);path('M-42 2 Q0 24 42 2','none','#ffdc99',6);break
  }
  return svg
}
function practiceLocalTime(seconds){
  return new Intl.DateTimeFormat(undefined,{weekday:'short',month:'short',day:'numeric',hour:'numeric',minute:'2-digit'}).format(new Date(seconds*1000))
}
function practiceClock(seconds){
  const total=Math.max(0,Math.floor(seconds)),h=Math.floor(total/3600),m=Math.floor(total%3600/60),s=String(total%60).padStart(2,'0')
  return h?`${h}:${String(m).padStart(2,'0')}:${s}`:`${m}:${s}`
}
let practiceSelection=null,practiceScope='',practiceDrag=null,suppressPracticeClick=false,practiceZone=''
function renderPractice(){
  const p=model.practice
  if($('practicePanel').hidden||!p)return
  practiceZone=Intl.DateTimeFormat().resolvedOptions().timeZone+'/'+new Date().getTimezoneOffset()
  const key=`${p.league}|${p.startsAt}`
  if(practiceScope!==key){practiceScope=key;practiceSelection=null}
  const selected=p.challenges.find(c=>c.slot===practiceSelection)??p.challenges.find(c=>c.active)??p.challenges[0]
  practiceSelection=selected?.slot??null
  const current=p.leagues.findIndex(l=>l.id===p.league)
  $('practiceLeague').replaceChildren(...p.leagues.map(l=>new Option(l.name,String(l.id))))
  $('practiceLeague').value=String(p.league)
  $('leagueTiles').replaceChildren(...Array.from({length:5},(_,i)=>{
    const offset=i-2,index=current+offset,league=p.leagues[index]
    if(!league){const gap=node('span','league-gap');gap.setAttribute('aria-hidden','true');return gap}
    const b=card('',league.name,()=>{if(!suppressPracticeClick)command('viewPractice',{league:league.id})});b.className='league-tile';b.dataset.distance=String(Math.abs(offset))
    b.setAttribute('aria-pressed',String(offset===0));b.setAttribute('aria-description','Available practice tier')
    const body=node('span','league-body');body.append(leagueArt(league.id));b.append(body,node('span','league-name',league.name));return b
  }))
  $('practicePrevious').disabled=stale||busy||current<=0
  $('practiceNext').disabled=stale||busy||current>=p.leagues.length-1
  const l=p.leagues[current]
  $('practiceRules').replaceChildren(...[[l.slots,'Weekly puzzles'],[l.attempts,'Attempts per puzzle'],['×'+l.undoMultiplier,'Undo penalty'],['—','Hints / checks']].map(([value,label])=>metric(value,label)))
  const score=$('practiceScore')
  const emblem=leagueArt(p.league);emblem.classList.add('league-score-art')
  score.replaceChildren(emblem,node('small','','This week '),node('strong','',p.weekScore.toFixed(2)),node('small','',' · Benchmark '+p.benchmark+' pts'))
  $('practiceOrbit').dataset.league=String(p.league)
  const weekday=new Intl.DateTimeFormat(undefined,{weekday:'short'})
  $('practiceCards').replaceChildren(...p.challenges.map(c=>{
    const status=c.active?'Open attempt':c.solved?'Solved':!c.released?'Locked':c.remaining===0?'Exhausted':'Released'
    const b=card('',`Inspect ${c.kind}`,()=>{practiceSelection=c.slot;renderPractice()})
    b.className='league-slot';b.dataset.slot=String(c.slot);b.dataset.state=status.toLowerCase().replace(' ','-')
    b.setAttribute('aria-pressed',String(c.slot===practiceSelection))
    b.setAttribute('aria-description',`${status} · ${c.released?'Released':'Opens'} ${practiceLocalTime(c.releaseAt)}`)
    b.append(node('span','league-weekday',weekday.format(new Date(c.releaseAt*1000))),planetDot(model.catalog.find(k=>k.name===c.kind)?.id),node('span','planet-label',c.kind))
    if(status!=='Released')b.append(node('span','league-slot-state',status==='Locked'?'🔒':status==='Solved'?'✓':status==='Exhausted'?'–':'◷'))
    return b
  }))
  const detail=$('practiceDetail');detail.replaceChildren()
  if(selected){
    const c=selected,desc=node('div','practice-description')
    desc.append(node('strong','',c.kind),node('small','',c.difficulty+' · '+c.benchmark+' pts'))
    if(c.solved&&c.score!=null)desc.append(node('small','practice-earned',c.score.toFixed(2)+' pts earned'))
    detail.append(planetDot(model.catalog.find(k=>k.name===c.kind)?.id),desc)
    const metrics=node('div','practice-metrics')
    const count=node('span','attempt-pips');count.setAttribute('role','img');count.setAttribute('aria-label',`${c.remaining} of ${c.maximum} attempts remaining`)
    for(let i=0;i<c.maximum;i++){const dot=node('i',i<c.remaining?'filled':'empty');dot.setAttribute('aria-hidden','true');count.append(dot)}
    if(c.referenceSeconds!=null){
      const time=node('span','reference-clock','◷ '+practiceClock(c.referenceSeconds));time.setAttribute('aria-label','Reference time '+practiceClock(c.referenceSeconds));metrics.append(time)
    }
    metrics.append(count);detail.append(metrics)
    if(!c.released){detail.append(node('small','practice-status','Opens '+practiceLocalTime(c.releaseAt)))}
    else if(c.active){
      // Read the exact existing resume key, never infer a new attempt from
      // a family name or reference time. The engine validates resume again.
      const parked=model.resume.filter(r=>{
        const parts=r.id.split('|'),day=Date.parse(parts[1]+'T00:00:00Z')/1000
        return parts.length===4&&parts[0]==='practice'&&Number(parts[2])===p.league&&Number(parts[3])===c.slot&&day>=p.startsAt&&day<p.closesAt
      })
      detail.append(node('small','practice-status',c.solved?'Open retry · Previous score recorded':'Open attempt · Clock running'))
      if(parked.length===1){
        const resume=card('Resume','Resume selected '+c.kind,()=>command('resume',{resumeID:parked[0].id}))
        resume.className='practice-open';detail.append(resume)
      }else detail.append(node('small','practice-status','Resume from saved puzzles'))
    }
    else if(c.remaining===0){detail.append(node('small','practice-status','No attempts left'))}
    else{
      const action=card(c.solved||c.remaining<c.maximum?'Retry':'Open',`Practice ${c.kind}`,()=>command('startPractice',{league:p.league,slot:c.slot}),!c.available)
      action.className='practice-open';action.setAttribute('aria-description',`${c.difficulty} · ${c.benchmark} pts · ${c.remaining} attempts left`)
      detail.append(action)
      if(!c.available)detail.append(node('small','practice-status',model.resume.some(r=>r.id.startsWith('practice|'))?'Finish or abandon the open attempt first':'Board unavailable'))
    }
  }
  updateLeagueDeadline()
}
function practiceStep(offset){
  const p=model?.practice;if(!p||stale||busy)return
  const index=p.leagues.findIndex(l=>l.id===p.league)+offset
  if(p.leagues[index])command('viewPractice',{league:p.leagues[index].id})
}
function updateLeagueDeadline(){
  const p=model?.practice,show=model?.mode==='practice'&&!(model.size&&!model.completed)&&p
  $('leagueDeadline').hidden=!show
  if(show){
    $('streakButton').hidden=true
    const fraction=Math.max(0,Math.min(1,(p.closesAt-Date.now()/1000)/Math.max(1,p.closesAt-p.startsAt)))
    $('leagueDeadline').style.setProperty('--week-remaining',fraction)
    $('leagueDeadline').setAttribute('aria-description','Closes '+practiceLocalTime(p.closesAt))
  }
}


function metric(value,label){const item=document.createElement('div');item.className='metric';const strong=document.createElement('strong');strong.textContent=value;const text=document.createElement('small');text.textContent=label;item.append(strong,text);return item}
function renderProfile(){
  const p=model.profile;if($('profilePanel').hidden||!p)return
  $('profileMetrics').replaceChildren(metric(p.solved,'Solved'),metric(model.streak,'Day streak'),metric(p.worldsCompleted,'Collections'))
  const cards=$('recordCards'),open=new Set([...cards.querySelectorAll('details[open]')].map(x=>x.dataset.kind))
  cards.replaceChildren(...p.records.map(record=>{
    const d=document.createElement('details');d.className='recordCard';d.dataset.kind=record.kind;d.open=open.has(record.kind)
    const title=document.createElement('summary');title.append(planetDot(record.kind),node('span','record-name',record.name+' · '+record.levels.filter(l=>l.solved).length+'/5'))
    d.append(title)
    for(const level of record.levels){
      const row=document.createElement('div');row.className='recordLevel'
      const name=document.createElement('span');name.textContent=level.difficulty+(level.solved?' ✓':'')
      const count=document.createElement('span');count.textContent=level.count?(p.legacyCounts?'≥':'')+level.count+(level.count===1?' solve':' solves'):level.solved?'Cleared':'—'
      const time=document.createElement('span');time.textContent=level.best!=null?Math.round(level.best)+'s':'—'
      row.append(name,count,time);d.append(row)
    }
    return d
  }))
  $('achievementSummary').textContent='Achievements · '+p.achievements.filter(a=>a.earned).length+'/'+p.achievements.filter(a=>a.available).length
  const filter=$('achievementFilter'),categories=[...new Set(p.achievements.map(a=>a.category))]
  const selectedCategory=categories.includes(filter.value)?filter.value:categories[0]
  filter.replaceChildren(...categories.map(category=>new Option(category,category)));filter.value=selectedCategory
  const ach=$('achievementCards');ach.replaceChildren()
  for(const category of [selectedCategory]){
    const heading=document.createElement('h3');heading.textContent=category;ach.append(heading)
    for(const a of p.achievements.filter(a=>a.category===category)){
      const row=document.createElement('article');row.className='achievement '+(a.earned?'earned':'')
      const badge=document.createElement('span');badge.className='badge';badge.textContent=a.earned?'✦':'◇';badge.setAttribute('aria-hidden','true')
      const desc=document.createElement('div');const title=document.createElement('strong');title.textContent=a.title
      const detail=document.createElement('small');detail.textContent=a.detail
      const status=document.createElement('small');status.textContent=a.earned?'Earned '+new Date(a.earnedOn*1000).toLocaleDateString():a.available?'Not yet earned':'Native ranked League only'
      desc.append(title,detail,status);row.append(badge,desc);row.setAttribute('aria-label',a.title+', '+(a.earned?'earned':a.available?'not yet earned':'native ranked League only'));ach.append(row)
    }
  }
  $('profileHonorCards').replaceChildren(...p.honors.map(h=>{
    const item=document.createElement('div');item.className='honor';item.style.borderColor='hsl('+h.hue*360+' 70% 60%)';item.textContent=h.name+' · '+h.origin
    if(h.equippable){const b=card(h.equipped?'Equipped':'Equip','Equip '+h.name,()=>command('equipHonor',{honorID:h.id}));b.setAttribute('aria-pressed',String(h.equipped));item.append(b)}
    return item
  }))
  if(!p.honors.length)$('profileHonorCards').textContent='Explore to earn honors.'
  $('reduceMotion').checked=model.reducedMotion
  $('hapticsSetting').hidden=typeof navigator.vibrate!=='function';$('hapticToggle').checked=model.haptics
}
let streakMonth=null,skyFocus=null,skyYaw=0,skyPitch=0,skyTravel=0,skyDrag=null
function profileSnapshot(includeSky=false){
  if(!command('profileSnapshot',{month:streakMonth,includeSky,skyFocus,skyYaw,skyPitch,skyTravel},false))return null
  return model.profile
}
const skyRewards=[['star','Stars'],['constellation','Constellations'],['nebula','Nebulae'],['galaxy','Galaxies'],['supernova','Supernovae'],['superbubble','Superbubbles']]
function renderStreak(){
  const p=profileSnapshot();const d=p?.streak;if(!d)return
  streakMonth=d.month
  $('streakHero').replaceChildren(metric(d.current,'Current'),metric(d.best,'Best'))
  const target=d.milestones.find(x=>!d.reached.includes(x))
  $('streakProgress').hidden=!target
  $('streakMilestone').textContent=target?'Next milestone '+Math.min(d.current,target)+'/'+target:'All milestones reached'
  if(target){$('streakProgress').max=target;$('streakProgress').value=Math.min(target,d.current)}
  $('streakExtras').replaceChildren(metric(d.freezes+'/'+d.freezeSlots,'Freezes'),metric(d.keysEarned,'Keys earned'),metric(d.freeAttempts,'Free attempts'))
  $('skyCounters').replaceChildren(...skyRewards.map(([id,name])=>{const count=d[name.toLowerCase()],singular=id==='superbubble'?'Superbubble':id[0].toUpperCase()+id.slice(1),label=count+' '+(count===1?singular:name);return card(label,label,()=>showSky(id))}))
  $('streakMilestones').replaceChildren(...d.milestones.map(m=>{const el=document.createElement('span');el.className='milestone '+(d.reached.includes(m)?'earned':'');el.textContent=m+'d'+(d.reached.includes(m)?' ✓':'');return el}))
  $('calendarMonth').textContent=new Intl.DateTimeFormat(undefined,{month:'long',year:'numeric',timeZone:'UTC'}).format(new Date(d.month*86400000))
  $('prevMonth').disabled=d.previousMonth==null;$('nextMonth').disabled=d.nextMonth==null
  $('prevMonth').onclick=()=>{streakMonth=d.previousMonth;renderStreak()}
  $('nextMonth').onclick=()=>{streakMonth=d.nextMonth;renderStreak()}
  const grid=$('calendarGrid');grid.replaceChildren(...['M','T','W','T','F','S','S'].map(x=>{const el=document.createElement('span');el.className='weekday';el.textContent=x;return el}))
  for(let i=1;i<(d.days[0]?.weekday??1);i++)grid.append(document.createElement('span'))
  for(const date of d.days){
    const marks=(date.supernova?'✳':date.nebula?'◉':date.star?'●':date.frozen?'❄':date.repairable?'·':'')
    const label=date.day+(date.today?' · today':'')+(date.stardust?' · '+date.stardust+' Stardust':'')+(date.supernova?' · Supernova':date.nebula?' · Nebula':date.star?' · Star':date.frozen?' · Freeze':date.repairable?' · Repairable':'')
    const b=card(date.number+'\n'+marks,label,()=>{
      if(model.size&&!model.completed&&!command('leave'))return
      if(!command('viewMode',{mode:'today'}))return
      dailyTier=null;command('viewDay',{day:dateNumber(date.day)})
      $('streakDialog').close()
    },!date.playable)
    if(date.today)b.classList.add('today');if(date.star||date.nebula||date.supernova)b.classList.add('earned')
    b.classList.add('calendarDay');grid.append(b)
  }
}
function showStreak(){
  if(!model||stale||busy)return
  persistPaused();render()
  streakMonth=null;$('streakTitle').textContent='Day streak';$('streakContent').hidden=false;$('skyContent').hidden=true
  renderStreak();if(!$('streakDialog').open)$('streakDialog').showModal()
}
function showSky(focus=null){
  if(!model||stale||busy)return
  persistPaused();render()
  skyFocus=focus;skyYaw=skyPitch=skyTravel=0
  $('streakContent').hidden=true;$('skyContent').hidden=false;$('streakTitle').textContent='Your Sky'
  renderSky();if(!$('streakDialog').open)$('streakDialog').showModal()
}
function renderSky(){
  const p=profileSnapshot(true),scene=p?.sky;if(!scene)return
  const el=$('skyScene');el.replaceChildren()
  const lines=document.createElementNS('http://www.w3.org/2000/svg','svg');lines.setAttribute('viewBox','0 0 100 100');lines.setAttribute('preserveAspectRatio','none');lines.setAttribute('aria-hidden','true')
  for(const l of scene.lines){const path=document.createElementNS('http://www.w3.org/2000/svg','line');for(const k of ['x1','y1','x2','y2'])path.setAttribute(k,l[k]);lines.append(path)}
  el.append(lines)
  for(const spot of scene.spots){
    const node=document.createElement(spot.style==='upcoming'?'span':'button');node.className='skySpot '+spot.style
    node.style.left=spot.x+'%';node.style.top=spot.y+'%';node.style.width=spot.size+'%';node.style.aspectRatio='1'
    if(spot.style==='upcoming'){node.setAttribute('aria-hidden','true')}else{node.setAttribute('aria-label',spot.label);node.onclick=()=>$('skyCaption').textContent=spot.label}
    el.append(node)
  }
  $('skyCaption').textContent=scene.spots.some(s=>s.style!=='upcoming')?'Choose a reward to visit.':'Clear five daily puzzles to form your first Star.'
}
const wrapAngle=x=>((x+Math.PI)%(2*Math.PI)+2*Math.PI)%(2*Math.PI)-Math.PI
const skyStep=(yaw,pitch,travel=0)=>{skyYaw=wrapAngle(skyYaw+yaw);skyPitch=wrapAngle(skyPitch+pitch);skyTravel=Math.max(-3,Math.min(3,skyTravel+travel));renderSky()}
$('skyLeft').onclick=()=>skyStep(-.28,0)
$('skyRight').onclick=()=>skyStep(.28,0)
$('skyUp').onclick=()=>skyStep(0,.28)
$('skyDown').onclick=()=>skyStep(0,-.28)
$('skyIn').onclick=()=>skyStep(0,0,.55)
$('skyOut').onclick=()=>skyStep(0,0,-.55)
$('skyHome').onclick=()=>{skyYaw=skyPitch=skyTravel=0;skyFocus=null;renderSky()}
$('skyScene').addEventListener('pointerdown',e=>{if(e.target.closest('button'))return;skyDrag={id:e.pointerId,x:e.clientX,y:e.clientY};$('skyScene').setPointerCapture(e.pointerId)})
$('skyScene').addEventListener('pointerup',e=>{if(skyDrag?.id!==e.pointerId)return;const dx=e.clientX-skyDrag.x,dy=e.clientY-skyDrag.y;skyDrag=null;skyStep(-dx/180,dy/180)})
$('skyScene').addEventListener('pointercancel',()=>{skyDrag=null})
$('streakButton').onclick=showStreak
$('profileStreak').onclick=showStreak
$('profileSky').onclick=()=>showSky()
$('openSky').onclick=()=>showSky()
$('returnStreak').onclick=()=>{if(!$('streakDialog').open)return;showStreak()}
$('streakClose').onclick=()=>$('streakDialog').close()
$('reduceMotion').onchange=()=>command('settings',{reducedMotion:$('reduceMotion').checked})
$('hapticToggle').onchange=()=>command('settings',{haptics:$('hapticToggle').checked})
$('achievementFilter').onchange=renderProfile
function renderDaily(){
  if($('dailyPanel').hidden||!model.daily)return
  const d=model.daily
  $('dailyDay').replaceChildren(...d.archive.map(day=>new Option(day,day)))
  if(!d.archive.includes(d.day))$('dailyDay').add(new Option(d.day,d.day))
  $('dailyDay').value=d.day;$('dailyDate').textContent=new Date(d.day+'T12:00:00').toLocaleDateString(undefined,{month:'short',day:'numeric',year:'numeric'});$('dailyDate').dataset.day=d.day
  if(!d.tiers.some(t=>t.id===dailyTier))dailyTier=d.tiers.find(t=>t.open&&t.puzzles.some(p=>!p.completed))?.id??d.tiers.findLast(t=>t.open)?.id
  $('dailySelector').replaceChildren(...d.tiers.map(t=>{
    const b=card('',t.name+' difficulty',()=>{dailyTier=t.id;renderDaily()})
    b.className='tier-button';b.dataset.locked=String(!t.open)
    b.setAttribute('aria-pressed',String(t.id===dailyTier))
    b.setAttribute('aria-description',t.open?(t.puzzles.every(p=>p.completed)?'Cleared':'Available'):'Locked, preview only')
    const art=node('span','tier-art');art.append(levelEmblem(t.id))
    if(!t.open||t.puzzles.every(p=>p.completed)){
      const mark=node('span','tier-state',t.open?'✓':'🔒');mark.setAttribute('aria-hidden','true');art.append(mark)
    }
    b.append(art,node('span','tier-name',t.name));return b
  }))
  $('dailyRewards').textContent=`Stardust ${d.stardust} · Streak ${d.streak} · Stars ${d.stars} · Nebulae ${d.nebulae} · Supernovae ${d.supernovae}`
  const tier=d.tiers.find(t=>t.id===dailyTier)
  $('dailyOrbit').dataset.tier=tier?.id??'beginner'
  $('dailyClear').textContent=(tier?.puzzles.filter(p=>p.completed).length??0)+'/'+(tier?.puzzles.length??5)
  $('dailyBody').replaceChildren(levelEmblem(tier?.id??'beginner'),$('dailyClear'))
  $('dailyOrbit').dataset.locked=String(!tier?.open)
  const prior=d.tiers[d.tiers.findIndex(t=>t.id===dailyTier)-1]
  $('dailyLock').hidden=!!tier?.open
  $('dailyLock').textContent=prior?'Clear '+prior.name+' to unlock '+tier.name+'.':'Difficulty unavailable.'
  if(!tier?.open){
    // Inspect a locked level just as on native. Do not reveal its puzzle
    // identities or create an admission action.
    $('dailyCards').replaceChildren(...Array.from({length:5},()=>node('span','orbit-planet unlit-planet')))
    return
  }
  $('dailyCards').replaceChildren(...(tier?.puzzles??[]).map(p=>{
    const parked=model.resume.find(r=>r.id===`daily|${d.day}|${p.kind}|${tier.id}`)
    const b=document.createElement('button');b.textContent=(parked?'Resume ':'')+p.name+(p.completed?' ✓':'');b.disabled=stale||busy||!tier.open
    b.onclick=()=>{if(parked){command('resume',{resumeID:parked.id});return}
      if(command('startDaily',{kind:p.kind,difficulty:tier.id})&&!localStorage.getItem(rulesSeenKey()))showRules()}
    b.setAttribute('aria-label',b.textContent);b.className='orbit-planet';cardPlanet(b,p.kind,(parked?'Resume ':'')+p.name+(p.completed?' ✓':''))
    return b
  }))
}
function choose(i) {
  if(model.moveBased) {
    const moves=model.legalMoves
    const direct=moves.find(m=>m.from===i&&(m.to===i||model.kind==='slidingTiles'))
    if(!direct&&i===selected){selected=null;render();return}
    const incoming=moves.filter(m=>m.to===i)
    const target=direct??moves.find(m=>m.from===selected&&m.to===i)??(model.kind==='pegSolitaire'&&selected==null&&incoming.length===1?incoming[0]:null)
    if(target) {
      const old=model.started
      selected=null
      if(command('move',{cell:target.from,to:target.to})&&!old&&model.started&&!model.completed){resume();render()}
    } else {selected=moves.some(m=>m.from===i)?i:null;render()}
  } else if(model.usesNumberPad) {selected=i;render();$('board').querySelector(`[data-cell="${i}"]`)?.focus()}
  else if(model.kind==='maze'){selected=i;render();$('board').querySelector(`[data-cell="${i}"]`)?.focus()}
  else {
    let value=model.entries[i]
    if(['shapeFit','mapColouring','nonogram'].includes(model.kind)) value=value===brush?null:brush
    else value=value==null?1:value===1?0:null
    selected=i; move(value)
  }
}
// Pointer capture belongs to the board, not a cell that the renderer replaces.
// One completed stroke is submitted as one shared PuzzleCore paint action.
let stroke=null,suppressPointerClick=false,mazePreviewFrame=0
const paintKinds=['nonogram','shapeFit']
const mazePoint=(x,y)=>{const r=board.getBoundingClientRect();return {x:(x-r.left-board.clientLeft)*model.size/board.clientWidth,y:(y-r.top-board.clientTop)*model.size/board.clientHeight}}
function clearMazePreview(){
  if(mazePreviewFrame){cancelAnimationFrame(mazePreviewFrame);mazePreviewFrame=0}
  board.querySelectorAll('.maze-preview').forEach(el=>el.remove())
}
function cancelMazeStroke(){
  if(!stroke?.maze)return
  stroke=null;clearMazePreview()
}
function mazeStrokeCurrent(current){
  return current?.maze&&current.generation===mazeGestureGeneration&&current.puzzleID===model?.puzzleID&&
    current.mode===model?.mode&&current.day===model?.activeDay
}
function previewMazeStroke(){
  const current=stroke
  if(mazePreviewFrame||!mazeStrokeCurrent(current)||!current.moved)return
  mazePreviewFrame=requestAnimationFrame(()=>{
    mazePreviewFrame=0
    if(stroke!==current||!mazeStrokeCurrent(current))return
    board.querySelectorAll('.maze-preview').forEach(el=>el.remove())
    // The same Swift trace handles real input and preview. JS only displays already
    // validated segments; no pathfinding, inferred links, or save write.
    const edges=JSON.parse(api.mazeTracePreview(JSON.stringify({size:model.size,layout:model.layout,points:current.points})))
    for(const edge of edges){
      if(model.mazeEdges.some(e=>e.from===edge.from&&e.to===edge.to))continue
      for(const [cell,other] of [[edge.from,edge.to],[edge.to,edge.from]]){
        const delta=other-cell,side=delta===1?'east':delta===-1?'west':delta===model.size?'south':'north'
        const link=node('span','maze-link maze-preview '+side)
        link.dataset.mazePreview=edge.from+'-'+edge.to;link.setAttribute('aria-hidden','true')
        board.querySelector(`[data-cell="${cell}"]`)?.append(link)
      }
    }
  })
}
function mazeCommand(type,extra={}){
  if(!model||model.kind!=='maze'||stale||busy||model.completed||(model.timed&&model.started&&!running))return false
  const wasStarted=model.started
  const ok=command(type,extra)
  if(ok&&!wasStarted&&model.timed&&model.started&&!model.completed){elapsed=model.elapsed;resume();render()}
  return ok
}
const board=$('board')
function strokeCell(x,y){
  const b=document.elementFromPoint(x,y)?.closest('button[data-cell]')
  if(!b||!board.contains(b)||b.disabled)return null
  const i=Number(b.dataset.cell)
  return Number.isInteger(i)&&model.givens[i]==null?{i,b}:null
}
function previewStroke(x,y){
  if(!stroke)return
  const cell=strokeCell(x,y)
  if(!cell||stroke.cells.has(cell.i))return
  stroke.cells.add(cell.i);cell.b.classList.add('stroke-preview')
}
board.addEventListener('pointerdown',e=>{
  if(!model||!(paintKinds.includes(model.kind)||model.kind==='maze')||e.button!==0||stale||busy||model.completed||(model.timed&&model.started&&!running))return
  if(model.kind==='maze'){
    e.preventDefault();board.setPointerCapture(e.pointerId)
    stroke={id:e.pointerId,maze:true,points:[mazePoint(e.clientX,e.clientY)],startX:e.clientX,startY:e.clientY,moved:false,startedAt:performance.now(),
      generation:mazeGestureGeneration,puzzleID:model.puzzleID,mode:model.mode,day:model.activeDay}
    return
  }
  const cell=strokeCell(e.clientX,e.clientY)
  if(!cell)return
  e.preventDefault()
  board.setPointerCapture(e.pointerId)
  const paint=brush
  stroke={id:e.pointerId,cells:new Set(),value:model.entries[cell.i]===paint?null:paint,startedAt:performance.now()}
  previewStroke(e.clientX,e.clientY)
})
board.addEventListener('pointermove',e=>{
  if(stroke?.id!==e.pointerId)return
  if(stroke.maze){for(const p of [...(e.getCoalescedEvents?.()??[]),e]){if(stroke.points.length<8192)stroke.points.push(mazePoint(p.clientX,p.clientY));if(Math.hypot(p.clientX-stroke.startX,p.clientY-stroke.startY)>=6)stroke.moved=true}previewMazeStroke();return}
  for(const p of e.getCoalescedEvents?.()??[e])previewStroke(p.clientX,p.clientY)
  previewStroke(e.clientX,e.clientY)
})
board.addEventListener('pointerup',e=>{
  if(stroke?.id!==e.pointerId)return
  if(!stroke.maze)previewStroke(e.clientX,e.clientY)
  const current=stroke;stroke=null
  if(board.hasPointerCapture(e.pointerId))board.releasePointerCapture(e.pointerId)
  suppressPointerClick=true;setTimeout(()=>{suppressPointerClick=false},0)
  if(current.maze){
    clearMazePreview()
    if(!mazeStrokeCurrent(current))return
    if(current.points.length<8192)current.points.push(mazePoint(e.clientX,e.clientY))
    const moved=current.moved||Math.hypot(e.clientX-current.startX,e.clientY-current.startY)>=6
    mazeCommand(moved?'mazeStroke':'mazeTap',{mazePoints:current.points,gestureElapsed:(performance.now()-current.startedAt)/1000});return
  }
  const wasStarted=model.started
  const ok=command('paint',{cells:[...current.cells],value:current.value,gestureElapsed:(performance.now()-current.startedAt)/1000})
  if(ok&&!wasStarted&&model.timed&&model.started&&!model.completed){elapsed=model.elapsed;resume();render()}
})
board.addEventListener('pointercancel',e=>{if(stroke?.id===e.pointerId){if(stroke.maze)cancelMazeStroke();else {stroke=null;render()}}})
board.addEventListener('lostpointercapture',e=>{if(stroke?.id===e.pointerId&&stroke.maze)cancelMazeStroke()})
board.addEventListener('click',e=>{if(suppressPointerClick&&e.detail>0){e.preventDefault();e.stopImmediatePropagation();suppressPointerClick=false}},true)
function move(value) {
  if (selected===null||!model||stale||busy||model.completed||(model.timed&&model.started&&!running)) return
  const wasStarted=model.started
  const ok=command(model.usesNumberPad&&pencil&&value!=null?'note':'set',{cell:selected,value})
  if(ok&&!wasStarted&&model.started&&!model.completed) {resume();render()}
  if(ok&&!model.completed)$('board').querySelector(`[data-cell="${selected}"]`)?.focus()
}
$('modeExplore').onclick=()=>command('viewMode',{mode:'explore'})
$('modeToday').onclick=()=>command('viewMode',{mode:'today'})
$('modeJourney').onclick=()=>command('viewMode',{mode:'journey'})
$('modePractice').onclick=()=>command('viewMode',{mode:'practice'})
$('modeProfile').onclick=()=>command('viewMode',{mode:'profile'})
$('worldCycle').onchange=()=>command('viewWorld',{packID:model.worlds.selected,cycle:Number($('worldCycle').value)})
$('journeyMap').onchange=()=>command('viewJourney',{map:Number($('journeyMap').value)})
$('advanceJourney').onclick=()=>command('advanceJourney')
$('practiceLeague').onchange=()=>command('viewPractice',{league:Number($('practiceLeague').value)})
$('practicePrevious').onclick=()=>practiceStep(-1)
$('practiceNext').onclick=()=>practiceStep(1)
$('leagueTiles').addEventListener('pointerdown',e=>{suppressPracticeClick=false;practiceDrag={x:e.clientX,y:e.clientY,id:e.pointerId,scope:practiceScope}})
$('leagueTiles').addEventListener('pointercancel',()=>{practiceDrag=null})
$('leagueTiles').addEventListener('pointerup',e=>{
  if(!practiceDrag||practiceDrag.id!==e.pointerId)return
  const x=e.clientX-practiceDrag.x,y=e.clientY-practiceDrag.y,scope=practiceDrag.scope;practiceDrag=null
  if(scope===practiceScope&&Math.abs(x)>40&&Math.abs(x)>Math.abs(y)){
    suppressPracticeClick=true;practiceStep(x<0?1:-1)
    setTimeout(()=>{suppressPracticeClick=false},0)
  }
})
$('leagueTiles').addEventListener('keydown',e=>{
  if(e.key==='ArrowLeft'||e.key==='ArrowRight'){
    e.preventDefault();practiceStep(e.key==='ArrowLeft'?-1:1)
    $('leagueTiles').querySelector('[aria-pressed="true"]')?.focus()
  }
})
$('leagueDeadline').onclick=()=>{
  if(!model?.practice)return
  $('leagueDeadlineText').textContent=practiceLocalTime(model.practice.closesAt)
  $('leagueDeadlineDialog').showModal()
}
$('leagueDeadlineClose').onclick=()=>$('leagueDeadlineDialog').close()
$('abandonPractice').onclick=()=>{if(confirm('Abandon this weekly practice attempt? It still counts toward this week’s attempt limit.')){stop();command('abandonPractice')}}
$('leave').onclick=()=>{stop();command('leave')}
let dailySwipe=null,dailySwiped=false
$('dailyCards').addEventListener('pointerdown',e=>{if(e.pointerType==='touch')dailySwipe={x:e.clientX,y:e.clientY}})
$('dailyCards').addEventListener('pointercancel',()=>{dailySwipe=null})
$('dailyCards').addEventListener('pointerup',e=>{if(!dailySwipe||!model.daily)return;const dx=e.clientX-dailySwipe.x,dy=e.clientY-dailySwipe.y;dailySwipe=null;if(Math.abs(dx)<50||Math.abs(dx)<Math.abs(dy))return;const tiers=model.daily.tiers;const next=tiers[tiers.findIndex(t=>t.id===dailyTier)+(dx<0?1:-1)];if(next){dailySwiped=true;setTimeout(()=>{dailySwiped=false},0);dailyTier=next.id;renderDaily()}})
$('dailyCards').addEventListener('click',e=>{if(dailySwiped&&e.detail>0){e.preventDefault();e.stopImmediatePropagation();dailySwiped=false}},true)
$('pause').onclick=()=>{cancelMazeStroke();if(running){stop();command('tick')}else if(model.started){if(model.mode==='practice'){if(!command('tick',{},false)||!model.size)return;elapsed=Math.max(elapsed,model.elapsed)}resume();render()}}
$('undo').onclick=()=>command('undo')
$('erase').onclick=()=>move(null)
$('notes').onclick=()=>{pencil=!pencil;render()}
$('rotatePiece').onclick=()=>{const state=pieceTransforms[brush]??{turn:0,flip:false};pieceTransforms[brush]={...state,turn:(state.turn+1)%4};render()}
$('flipPiece').onclick=()=>{const state=pieceTransforms[brush]??{turn:0,flip:false};pieceTransforms[brush]={...state,flip:!state.flip};render()}
$('hint').onclick=()=>command('hint')
// How to play: the shared rules, opened by the player or by itself on a first puzzle. Opening it
// pauses the clock, and the game stays paused until the player taps Resume (CLAUDE.md).
const rulesSeenKey=()=>`logiverse.web.rules-seen.${model.kind}`
function showRules(){
  if(!model)return
  persistPaused();render()
  $('rulesTitle').textContent=`How to play ${model.kindName}`
  $('rulesCredit').textContent=model.catalog.find(k=>k.id===model.kind)?.credit??''
  $('rulesList').replaceChildren(...(model.rules??[]).map(text=>{const li=document.createElement('li');li.textContent=text;return li}))
  if(!$('rules').open)$('rules').showModal()
  localStorage.setItem(rulesSeenKey(),'1')
}
$('rulesButton').onclick=showRules
$('restartPuzzle').onclick=()=>{persistPaused();render();$('restartDialog').showModal()}
$('restartCancel').onclick=()=>$('restartDialog').close()
$('restartConfirm').onclick=()=>{if(command('restart'))$('restartDialog').close();else {$('restartDialog').close();render()}}
$('rulesClose').onclick=()=>$('rules').close()
$('check').onclick=()=>{
  // Check only reports. Taking the mistakes out is the player's choice.
  if (!command('check')||!model.checkCount) return
  const what=model.kind==='maze'?`${model.checkCount} wrong edge${model.checkCount===1?'':'s'}`:model.checkCount===1?'1 mistake':`${model.checkCount} mistakes`
  const cost=model.checkSeconds?`adds ${model.checkSeconds}s`:'adds no time'
  const action=model.kind==='maze'?'Remove':'Undo'
  if (confirm(`${what}. ${action==='Remove'?'Removing':'Undoing'} ${model.checkCount===1?'it':'them'} ${cost}. ${action}?`)) command('fix')
}
$('refill').onclick=()=>command('refill')
document.addEventListener('keydown',e=>{
  // How to play holds the game: no board edits behind it.
  if($('freePlayDialog').open || $('quickGameDialog').open || $('archiveDialog').open || $('walletDialog').open || $('rules').open || $('streakDialog').open || $('restartDialog').open || e.target instanceof HTMLSelectElement || e.target instanceof HTMLInputElement || e.defaultPrevented) return
  if(model?.kind==='maze'&&model.size&&!model.completed&&!stale&&!busy&&(!model.timed||!model.started||running)&&board.contains(e.target)){
    const i=Number(e.target.closest('button[data-cell]')?.dataset.cell)
    const directions={ArrowUp:[-model.size,1],ArrowRight:[1,2],ArrowDown:[model.size,4],ArrowLeft:[-1,8]}
    const d=directions[e.key]
    if(d&&Number.isInteger(i)){
      e.preventDefault()
      const to=i+d[0]
      if(!(model.layout[i]&d[1])||to<0||to>=model.size**2||(d[1]===2&&i%model.size===model.size-1)||(d[1]===8&&i%model.size===0))return
      if(e.shiftKey&&!e.altKey){mazeCommand('mazeDraw',{cells:[i,to]})}
      else if(e.altKey&&!e.shiftKey){mazeCommand('mazeRemove',{mazeEdge:{from:Math.min(i,to),to:Math.max(i,to)}})}
      selected=to;render();board.querySelector(`[data-cell="${to}"]`)?.focus();return
    }
  }
  if(!model?.usesNumberPad)return
  if(/^[1-9]$/.test(e.key)&&model.symbols.includes(Number(e.key))){e.preventDefault();move(Number(e.key))}
  else if(e.key==='Backspace'||e.key==='Delete'){e.preventDefault();move(null)}
})
function persistPaused() { cancelMazeStroke(); if(model&&running&&!stale){stop();command('tick')} }
document.addEventListener('visibilitychange',()=>{if(document.hidden)persistPaused()})
window.addEventListener('pagehide',persistPaused)
window.addEventListener('storage',e=>{
  if(e.key===saveKey&&e.newValue!==saved){stale=true;stop();render();status('Another tab changed your save. Reload to continue.')}
})
setInterval(updateClock,1000)
setInterval(()=>{if(running&&model&&!busy&&!stale)command('tick',{},false)},5000)
setInterval(()=>{if(model&&!running&&!busy&&!stale)command('view',{},false)},60000)
// A private preview can provide a test-only, already initialized H5 function.
// Production has no publisher tag, no SDK network traffic and no ad button.
const showReward=createRewardedFlow({
  adBreak: options => h5Test(options),
  onPause:()=>{stop();if(model?.started&&!model.completed)command('tick',{},false)},
  onAward:()=> {
    if(!command('adViewed',{adID},false))return null
    return model.adCredit
  },
  onCancel:()=> { if(adID)command('adCancel',{adID},false) },
  onFinish:(message,locked=false)=>{busy=false;placementLocked=locked;if(!locked)adID=null;render();if(!stale)status(message)}
})
$('ad').onclick=()=>{
  if(stale||busy||placementLocked||!eligible()||typeof h5Test!=='function') return
  const requestCost=cost()
  adID=crypto.randomUUID()
  if(!command('adAuthorize',{cost:requestCost,adID},false)){adID=null;render();return}
  busy=true;render()
  if(!showReward({cost:requestCost,stillEligible:()=>!stale})){
    command('adCancel',{adID},false);adID=null;busy=false;render()
  }
}
try {
  api=(await init({module:loadWasm(),getImports:()=>({})})).exports
  saveKey=api.webSaveNamespace()
  saved=localStorage.getItem(saveKey)??''
  const fresh=!saved
  if(!command('adReset'))throw Error('Could not restore the local game')
  if(fresh)command('viewMode',{mode:'today'})
  elapsed=model.elapsed
  render()
  if('serviceWorker' in navigator)void navigator.serviceWorker.register('./service-worker.js').catch(error=>console.warn('Offline shell unavailable',error))
  void loadPrivateH5Test().then(provider=>{h5Test=provider;render()})
}catch(e){status(`Web preview unavailable: ${e.message}`)}
