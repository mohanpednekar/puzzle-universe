// Browser presentation only. Generation, legality, edits, undo and scoring are in PuzzleCore.
const colours=['#354052','#8b67c8','#3c9db0','#d79a50','#c96989','#72ae83','#7b92c0','#ac8b6d']
const colour=v=>colours[v%colours.length]
function contrast(hex){const v=hex.slice(1).match(/.{2}/g).map(x=>parseInt(x,16)/255).map(x=>x<=.04045?x/12.92:((x+.055)/1.055)**2.4);return .2126*v[0]+.7152*v[1]+.0722*v[2]>.179?'#000':'#fff'}
function orient(points,state={turn:0,flip:false}){let p=points.map(([r,c])=>[r,state.flip?-c:c]);for(let i=0;i<state.turn;i++)p=p.map(([r,c])=>[c,-r]);const mr=Math.min(...p.map(x=>x[0])),mc=Math.min(...p.map(x=>x[1]));return p.map(([r,c])=>[r-mr,c-mc])}
const el=(tag,cls,text)=>{const e=document.createElement(tag);if(cls)e.className=cls;if(text!=null)e.textContent=text;return e}
const op={add:'+',subtract:'−',multiply:'×',divide:'÷'}
function clue(grid,values,row,col,label,nonogram=false,vertical=false){
  const visible=nonogram?(values.length?values:[0]):values.filter(x=>x!==0)
  const e=el('span','edge-clue'+(nonogram?(vertical?' nonogram-top':' nonogram-left'):'') )
  for(const value of visible)e.append(el('span','clue-digit',value))
  e.style.gridRow=row;e.style.gridColumn=col;e.setAttribute('aria-label',label+': '+visible.join(', '));grid.append(e)
}
function boundary(b,m,i,regions){
  const n=m.size, r=Math.floor(i/n), c=i%n
  for(const [side,j,edge] of [['Top',i-n,r===0],['Right',i+1,c===n-1],['Bottom',i+n,r===n-1],['Left',i-1,c===0]])
    if(edge||regions[i]!==regions[j])b.style['border'+side]='2px solid #b8bde2'
}
export function renderBoard(grid,m,{selected,hintCells,blocked,onCell}){
  grid.replaceChildren()
  if(!m.size)return
  const n=m.size,k=m.kind
  const clueGrid=k==='nonogram'||k==='skyscrapers', both=k==='skyscrapers'
  if(k==='nonogram'){
    const row=Math.max(1,...m.rowClues.map(c=>c.length)),col=Math.max(1,...m.columnClues.map(c=>c.length))
    grid.style.gridTemplateColumns=`minmax(30px,${Math.max(1,row*.6)}fr) repeat(${n},minmax(0,1fr))`
    grid.style.gridTemplateRows=`minmax(24px,${Math.max(1,col*.62)}fr) repeat(${n},minmax(0,1fr))`
  }else{grid.style.gridTemplateColumns='';grid.style.gridTemplateRows=''}
  grid.dataset.kind=k
  grid.style.setProperty('--size',k==='towerOfHanoi'||k==='waterJugs'?3:n+(clueGrid?(both?2:1):0))
  if(clueGrid){
    for(let i=0;i<n;i++){
      clue(grid,both?m.columnClues[i].slice(0,1):m.columnClues[i],1,i+2,'Column '+(i+1),k==='nonogram',true)
      clue(grid,both?m.rowClues[i].slice(0,1):m.rowClues[i],i+2,1,'Row '+(i+1),k==='nonogram',false)
      if(both){clue(grid,m.columnClues[i].slice(1),n+2,i+2,'Bottom column '+(i+1));clue(grid,m.rowClues[i].slice(1),i+2,n+2,'Right row '+(i+1))}
    }
  }
  const special=k==='towerOfHanoi'||k==='waterJugs'
  const regions=k==='sudoku'?m.entries.map((_,i)=>Math.floor(i/n/Math.sqrt(n))*Math.sqrt(n)+Math.floor(i%n/Math.sqrt(n))):
    k==='jigsawSudoku'||k==='mapColouring'?m.layout:
    m.cages.length?m.entries.map((_,i)=>m.cages.findIndex(c=>c.cells.includes(i))):null
  const count=special?3:m.entries.length
  for(let i=0;i<count;i++){
    const v=m.entries[i],given=m.givens[i]!=null,b=el('button','cell')
    b.type='button';b.dataset.cell=i
    let label='Row '+(Math.floor(i/n)+1)+', column '+(i%n+1)+', '+(given?'given ':'')+(v??'empty')
    let value=v??(m.notes[i]?.length?m.notes[i].join(' '):'')
    if(v==null&&m.notes[i]?.length)b.classList.add('pencil')
    if(given)b.classList.add('given')
    if(clueGrid){b.style.gridRow=Math.floor(i/n)+2;b.style.gridColumn=i%n+2}
    if(regions)boundary(b,m,i,regions)
    if(k==='maze'){
      for(const [side,bit] of [['Top',1],['Right',2],['Bottom',4],['Left',8]])b.style['border'+side]=(m.layout[i]&bit)?'1px solid transparent':'2px solid #c0cce8'
      value=given?(i%n===0?'→':'⚑'):''
      const links=m.mazeEdges.filter(e=>e.from===i||e.to===i)
      for(const edge of links){
        const other=edge.from===i?edge.to:edge.from,delta=other-i
        const side=delta===1?'east':delta===-1?'west':delta===n?'south':'north'
        const line=el('span','maze-link '+side);line.dataset.mazeEdge=edge.from+'-'+edge.to;line.setAttribute('aria-hidden','true');b.append(line)
      }
      const directions=links.map(e=>{const d=(e.from===i?e.to:e.from)-i;return d===1?'east':d===-1?'west':d===n?'south':'north'})
      label+=directions.length?', drawn '+directions.join(', '):', no drawn edges'
      b.setAttribute('aria-keyshortcuts','Shift+ArrowUp Shift+ArrowRight Shift+ArrowDown Shift+ArrowLeft Alt+ArrowUp Alt+ArrowRight Alt+ArrowDown Alt+ArrowLeft')
    }
    if(k==='slidingTiles'){value=v===0?'':v;label=(v===0?'Blank':'Tile '+v)+', row '+(Math.floor(i/n)+1)+', column '+(i%n+1);if(v===0)b.classList.add('sliding-blank')}
    if(k==='takuzu')value=v==null?'':v===1?'●':'○'
    if(k==='queens')value=v==null?'':v===1?'♛':'×'
    if(k==='nonogram'){value=v===0?'×':'';if(v===1)b.classList.add('filled')}
    if(k==='lightUp'){
      value=m.layout[i]!==-1?(m.layout[i]===-2?'':m.layout[i]):v===1?'☀':v===0?'×':''
      if(m.layout[i]!==-1)b.classList.add('wall')
      else if(v===1)b.classList.add('lamp')
      else if(m.litCells.includes(i))b.classList.add('lit')
      label+=m.layout[i]!==-1?', wall '+value:''
    }
    if(k==='loneNumbers'){value=m.layout[i];if(v===1)b.classList.add('shaded');if(v===0)b.classList.add('marked');label+=', number '+value}
    if(k==='shapeFit'&&given){b.classList.add('offboard');value=''}
    else if(k==='shapeFit'||k==='mapColouring'){
      if(v!=null){b.style.background=colour(v);b.style.color=contrast(colour(v))}
      value=v??''; if(k==='mapColouring')label+=', region '+(m.layout[i]+1)
    }
    if(k==='pegSolitaire'){
      if(!m.layout[i])b.classList.add('offboard')
      value=v===1?'●':'○'
      if(m.target.includes(i)){b.classList.add('target');label+=', target hole'}
    }
    if(k==='sowing'||k==='storehouseSowing'){
      if(m.layout[i]===-1)b.classList.add('offboard')
      if(i===(k==='sowing'?0:2*n-1)){b.classList.add('target');label+=', store'}
      value=v??''
    }
    if(special){
      b.classList.add('vessel')
      if(k==='towerOfHanoi'){
        const discs=m.entries.slice(0,n).flatMap((peg,d)=>peg===i?[d+1]:[])
        label='Peg '+(i+1)+', discs '+(discs.join(', ')||'empty')+(m.layout[n+1]===i?', target':'')
        if(m.layout[n+1]===i)b.classList.add('target')
        const stack=el('span','stack')
        for(const d of discs){const disc=el('span','disc',d);disc.style.width=(30+60*d/n)+'%';stack.append(disc)}
        b.append(stack,el('span','vessel-label','Peg '+(i+1)))
      }else{
        label='Jug '+(i+1)+', '+v+' of '+m.layout[i]+', target '+m.target[i]
        const tank=el('span','tank'),water=el('span','water')
        water.style.height=100*v/m.layout[i]+'%';tank.append(water,el('span','amount',v+'/'+m.layout[i]))
        b.append(tank,el('span','vessel-label','Target '+m.target[i]))
      }
    }else b.append(el('span','value',value))
    if(k==='futoshiki')for(const q of m.inequalities){
      const left=Math.min(q.less,q.greater),right=Math.max(q.less,q.greater)
      if(i!==left)continue
      const horizontal=right-left===1, mark=horizontal?(q.less===left?'<':'>'):(q.less===left?'⌃':'⌄')
      b.append(el('span','relation '+(horizontal?'right':'down'),mark));label+=', '+(q.less===left?'less':'greater')+' than adjacent '+(horizontal?'right':'below')
    }
    if(k==='kropki')for(const [side,dot] of [['right',m.layout[i]%3],['down',Math.floor(m.layout[i]/3)]])
      if(dot){b.append(el('span','relation '+side+' dot '+(dot===1?'white':'black')));label+=', '+(dot===1?'white':'black')+' dot '+side}
    const cage=m.cages.find(c=>Math.min(...c.cells)===i)
    if(cage){const t=cage.target+(k==='cageMath'?op[cage.operation]??'':'');b.append(el('span','cage-clue',t));label+=', cage '+t}
    if(selected===i)b.classList.add('selected')
    if(m.conflicts.includes(i))b.classList.add('conflict')
    if(hintCells.includes(i))b.classList.add('focus')
    const legal=m.legalMoves.some(move=>move.from===i || move.from===selected&&move.to===i) || (k==='pegSolitaire'&&selected==null&&m.legalMoves.filter(move=>move.to===i).length===1)
    if(m.moveBased&&legal)b.classList.add('legal')
    if(m.moveBased&&selected!=null&&m.legalMoves.some(move=>move.from===selected&&move.to===i))b.classList.add('destination')
    b.disabled=blocked||(m.moveBased? !legal&&selected!==i:given&&k!=='maze')
    b.setAttribute('aria-label',label)
    b.onclick=()=>onCell(i)
    grid.append(b)
  }
}
export function renderPad(pad,m,{selected,brush,pieceTransforms={},blocked,onValue,onBrush}){
  pad.replaceChildren()
  const tray=['shapeFit','mapColouring','nonogram'].includes(m.kind)
  const values=m.usesNumberPad?m.symbols:tray?m.symbols:[]
  pad.style.setProperty('--columns',Math.min(9,Math.max(1,values.length)))
  for(const v of values){
    const b=el('button','pad-key',m.kind==='nonogram'?(v===1?'Fill':'Cross'):v)
    b.type='button'
    if(tray){
      b.setAttribute('aria-pressed',String(brush===v))
      b.setAttribute('aria-label',m.kind==='nonogram'?(v===1?'Fill':'Cross'):m.kind==='shapeFit'?'Piece '+v:'Colour '+v)
      if(m.kind==='mapColouring')b.style.background=colour(v)
      if(m.kind==='shapeFit'){
        const shape=orient(m.pieces[v-1]??[],pieceTransforms[v]),s=el('span','piece')
        const cols=Math.max(0,...shape.map(p=>p[1]))+1,rows=Math.max(0,...shape.map(p=>p[0]))+1
        s.style.gridTemplateColumns='repeat('+cols+', 10px)';s.style.gridTemplateRows='repeat('+rows+', 10px)'
        for(const [r,c] of shape){const tile=el('span','tile');tile.style.gridRow=r+1;tile.style.gridColumn=c+1;tile.style.background=colour(v);s.append(tile)}
        b.append(s)
      }
      b.onclick=()=>onBrush(v)
    }else{b.setAttribute('aria-label','Enter '+v);b.onclick=()=>onValue(v)}
    b.disabled=blocked||(!tray&&selected==null);pad.append(b)
  }
}
