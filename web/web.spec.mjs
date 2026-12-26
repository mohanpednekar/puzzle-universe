import { test, expect } from '@playwright/test'
import { readFileSync, writeFileSync } from 'node:fs'

// Use the player-facing Atlas -> Free Play catalogue -> planet -> difficulty
// route. The same controls are available to keyboard and touch.
async function readyAtlas(page){
  const atlas=page.getByRole('button',{name:'Atlas',exact:true})
  await expect(atlas).toBeEnabled({timeout:60000})
  await atlas.click()
  await expect(page.getByRole('button',{name:/^All \d+ puzzles$/})).toBeEnabled({timeout:30000})
}
async function openCatalogue(page){
  await page.getByRole('button',{name:/^All \d+ puzzles$/}).click()
  const dialog=page.getByRole('dialog',{name:'Free Play',exact:true})
  await expect(dialog).toBeVisible()
  return dialog
}
async function openFree(page,kind='sudoku'){
  const catalog=await openCatalogue(page)
  const planet=catalog.getByRole('button',{name:/ planet$/}).and(catalog.locator('[data-kind="'+kind+'"]'))
  await expect(planet).toBeVisible()
  await planet.click()
  const sheet=page.locator('#quickGameDialog')
  await expect(sheet).toBeVisible()
  return sheet
}
async function startFree(page,kind='sudoku',difficulty='Lunar'){
  const sheet=await openFree(page,kind)
  await sheet.getByRole('button',{name:difficulty,exact:true}).click()
}
async function assertQuickSolar(page,kind,unlocked){
  const sheet=await openFree(page,kind)
  if(unlocked)await expect(sheet.getByRole('button',{name:'Solar',exact:true})).toBeEnabled()
  else await expect(sheet.getByRole('button',{name:'Solar',exact:true})).toBeDisabled()
  await sheet.getByRole('button',{name:'Close puzzle details',exact:true}).click()
}
async function assertDailyDate(page,day){
  await expect(page.locator('#dailyDate')).toBeVisible()
  await expect(page.locator('#dailyDate')).toHaveAttribute('data-day',day)
}

test('shared WASM engine and resources', async ({ page })=>{
  await page.goto('/')
  const result=await page.evaluate(async()=>{
    const {init}=await import('/engine/index.js')
    const {loadWasm}=await import('/wasm-payload.js')
    return JSON.parse((await init({module:loadWasm(),getImports:()=>({})})).exports.webEngineSmoke())
  })
  expect(result.valid).toBe('true')
  expect(result.size).toBe('9')
  expect(result.kindCount).toBe(process.env.LOGIVERSE_INTERNAL_PUZZLES==='true'?'24':'23')
  expect(Number(result.packCount)).toBeGreaterThan(0)
  expect(result.id).toBe('sudoku-beginner-42')
})
function solve(board) {
  const open=board.indexOf(0); if(open<0)return true
  const r=Math.floor(open/9), c=open%9
  for(let n=1;n<=9;n++){
    let ok=true
    for(let i=0;i<9;i++){
      if(board[r*9+i]===n||board[i*9+c]===n||board[(Math.floor(r/3)*3+Math.floor(i/3))*9+Math.floor(c/3)*3+(i%3)]===n){ok=false;break}
    }
    if(ok){board[open]=n;if(solve(board))return true;board[open]=0}
  }
  return false
}
test('real seeded board, local balance, difficulty progression and reload',async({page})=>{
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await expect(page.getByLabel('Photon Core')).toHaveText('10/10')
  await assertQuickSolar(page,'sudoku',false)
  await expect(page.getByRole('button',{name:/Watch a test ad/})).toHaveCount(0)
  await startFree(page)
  await page.getByRole('button',{name:'Got it'}).click()
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
  const cells=page.getByRole('button',{name:/^Row \d+, column \d+, /})
  await expect(cells).toHaveCount(81)
  const labels=await cells.evaluateAll(nodes=>nodes.map(n=>n.getAttribute('aria-label')))
  const grid=labels.map(l=>Number(l.match(/given (\d+)$/)?.[1]??0)), solution=[...grid]
  expect(solve(solution)).toBe(true)
  const blanks=grid.map((n,i)=>n===0?i:-1).filter(i=>i>=0)
  expect(blanks.length).toBeGreaterThan(0)
  const enter=async i=>{
    await page.getByRole('button',{name:`Row ${Math.floor(i/9)+1}, column ${i%9+1}, empty`,exact:true}).click()
    await page.getByRole('button',{name:`Enter ${solution[i]}`,exact:true}).click()
  }
  await enter(blanks[0])
  await page.reload()
  await expect(page.getByRole('button',{name:'Resume'})).toBeEnabled({timeout:30000})
  await page.getByRole('button',{name:'Resume'}).click()
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
  for(const i of blanks.slice(1))await enter(i)
  await expect(page.locator('#status')).toHaveText('Puzzle solved!')
  await expect(page.locator('#record')).toContainText('Solved 1')
  await assertQuickSolar(page,'sudoku',true)
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
})

test('explicit test ad dismissal and completion, actual local balance, paused board',async({page})=>{
  // Only the provider is mocked. Real shared engine, normal board/actions and actual save.
  await page.clock.install()
  await page.route('**/?seed=43',async route=>{
    const response=await route.fetch()
    const body=(await response.text()).replace('<head>','<head><meta name="logiverse-h5-test-publisher" content="ca-pub-0000000000000000">')
    await route.fulfill({response,body})
  })
  await page.route('https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js?*',route=>route.fulfill({contentType:'application/javascript',body:`
    const old=window.adsbygoogle;
    window.adsbygoogle={push(options){
      if(options.onReady){options.onReady();return}
      options.beforeReward(()=>{options.beforeAd();window.testPlacement=options})
    }};
    old.forEach(item=>window.adsbygoogle.push(item));
  `}))
  await page.goto('/?seed=43')
  await readyAtlas(page)
  await startFree(page)
  await page.getByRole('button',{name:'Got it'}).click()
  const cell=page.getByRole('button',{name:/^Row \d+, column \d+, empty$/}).first()
  await cell.click()
  await page.getByRole('button',{name:'Enter 1',exact:true}).click()
  for(let i=0;i<9;i++) await page.getByRole('button',{name:'Check · 1',exact:true}).click()
  await expect(page.getByLabel('Photon Core')).toHaveText('0/10')
  const ad=page.getByRole('button',{name:/Watch a test ad/})
  await expect(ad).toBeEnabled()
  await ad.click()
  await page.evaluate(()=>{window.testPlacement.adDismissed();window.testPlacement.afterAd();window.testPlacement.adBreakDone({breakStatus:'dismissed'})})
  await expect(page.getByLabel('Photon Core')).toHaveText('0/10')
  await expect(page.getByRole('button',{name:'Resume'})).toBeEnabled()
  await ad.click()
  // Advance only wall time, so a legitimate natural refill happens while the ad is open.
  await page.clock.setSystemTime(new Date((await page.evaluate(()=>Date.now()))+3600000))
  await page.evaluate(()=>{window.testPlacement.adViewed();window.testPlacement.afterAd();window.testPlacement.adBreakDone({breakStatus:'viewed'});window.testPlacement.adBreakDone({breakStatus:'viewed'})})
  await expect(page.getByLabel('Photon Core')).toHaveText('6/10')
  await expect(page.getByRole('button',{name:'Resume'})).toBeEnabled()
  await expect(page.locator('#status')).toHaveText('5 Photons credited.')
  await page.reload()
  await expect(page.getByLabel('Photon Core')).toHaveText('6/10',{timeout:30000})
  await expect(page.getByRole('button',{name:'Resume'})).toBeEnabled()
})

test('purchased hint remains visible across HUD ticks and selection',async({page})=>{
  await page.clock.install()
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page)
  await page.getByRole('button',{name:'Got it'}).click()
  await page.getByRole('button',{name:/^Row \d+, column \d+, empty$/}).first().click()
  await page.getByRole('button',{name:'Enter 1',exact:true}).click()
  await page.getByRole('button',{name:'Hint · 1',exact:true}).click()
  await expect(page.locator('#hintText')).not.toBeEmpty()
  const hint=await page.locator('#hintText').innerText()
  await page.clock.fastForward(6000)
  await page.getByRole('button',{name:/^Row \d+, column \d+, empty$/}).first().click()
  await expect(page.locator('#hintText')).toHaveText(hint)
  await expect(page.getByLabel('Photon Core')).toHaveText('8/10')
})

test('How to play opens on the first puzzle and reopens from above the board',async({page})=>{
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page)
  const rules=page.getByRole('dialog',{name:'How to play Sudoku'})
  await expect(rules).toBeVisible()
  await expect(rules).toContainText('Each row, column and 3×3 box contains every digit exactly once.')
  await page.getByRole('button',{name:'Got it'}).click()
  await expect(rules).toBeHidden()
  // Hint and Check sit above the board; the free play controls stay below it.
  const boardTop=(await page.locator('#board').boundingBox()).y
  for(const name of ['How to play',/^Hint/,/^Check/]) expect((await page.getByRole('button',{name}).boundingBox()).y).toBeLessThan(boardTop)
  for(const name of ['Undo','Erase','Notes']) expect((await page.getByRole('button',{name,exact:true}).boundingBox()).y).toBeGreaterThan(boardTop)
  // Number keys do nothing to the board while How to play is open.
  const empty=page.getByRole('button',{name:/^Row \d+, column \d+, empty$/})
  const blanks=await empty.count()
  await empty.first().click()
  await page.getByRole('button',{name:'How to play'}).click()
  await expect(rules).toBeVisible()
  await page.keyboard.press('5')
  await page.getByRole('button',{name:'Got it'}).click()
  await expect(empty).toHaveCount(blanks)
  await expect(page.locator('#clock')).toHaveText('0:00')
  await page.reload()
  await expect(page.getByRole('button',{name:'How to play'})).toBeEnabled({timeout:30000})
  await expect(rules).toBeHidden()
})

test('a paid hint opens to its rule for free on the same board',async({page})=>{
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page)
  await page.getByRole('button',{name:'Got it'}).click()
  await page.getByRole('button',{name:/^Row \d+, column \d+, empty$/}).first().click()
  await page.getByRole('button',{name:'Enter 1',exact:true}).click()
  await page.getByRole('button',{name:'Hint · 1',exact:true}).click()
  await expect(page.getByLabel('Photon Core')).toHaveText('8/10')
  const look=await page.locator('#hintText').innerText()
  expect(look).not.toBe('')
  await page.getByRole('button',{name:'Hint · free',exact:true}).click()
  await expect(page.getByLabel('Photon Core')).toHaveText('8/10')
  await expect(page.locator('#hintText')).not.toHaveText(look)
  const rule=await page.locator('#hintText').innerText()
  await page.getByRole('button',{name:'Hint · free',exact:true}).click()
  await expect(page.getByLabel('Photon Core')).toHaveText('8/10')
  await expect(page.locator('#hintText')).toHaveText(rule)
})

test('Only earlier entries cost time to undo, and the level carries over a new move',async({page})=>{
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page)
  await page.getByRole('button',{name:'Got it'}).click()
  const empties=page.getByRole('button',{name:/^Row \d+, column \d+, empty$/})
  const labels=[]
  for (const i of [0,1,2]) labels.push(await empties.nth(i).getAttribute('aria-label'))
  const fill=async(label)=>{await page.getByRole('button',{name:label,exact:true}).click();await page.getByRole('button',{name:'Enter 1',exact:true}).click()}
  for (const label of labels) await fill(label)
  await page.getByRole('button',{name:'Undo',exact:true}).click()
  await page.getByRole('button',{name:'Undo +1s',exact:true}).click()
  await expect(page.getByRole('button',{name:'Undo +2s',exact:true})).toBeEnabled()
  await page.reload()
  await expect(page.getByRole('button',{name:'Resume'})).toBeEnabled({timeout:30000})
  await page.getByRole('button',{name:'Resume'}).click()
  await expect(page.getByRole('button',{name:'Undo +2s',exact:true})).toBeEnabled()
  await fill(labels[1])
  await page.getByRole('button',{name:'Undo',exact:true}).click()
  await expect(page.getByRole('button',{name:'Undo +2s',exact:true})).toBeEnabled()
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
})

test.use({actionTimeout:10_000})
const families=['sudoku','futoshiki','takuzu','nonogram','latinSquare','magicSquare','maze','pegSolitaire','shapeFit','sowing','queens','mapColouring','knightsTour','storehouseSowing','towerOfHanoi','waterJugs','skyscrapers','kropki','jigsawSudoku','sumCages','cageMath','lightUp','loneNumbers']
for(const kind of families) test('playable family: '+kind,async({page},testInfo)=>{
  test.setTimeout(35_000)
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page,kind)
  await page.getByRole('button',{name:'Got it'}).click()
  const board=page.locator('#board')
  await expect(board).toHaveAttribute('data-kind',kind)
  const cells=board.getByRole('button')
  const before=await cells.allTextContents()
  const enabled=board.locator('button:enabled')
  await expect(enabled.first()).toBeVisible()
  if(kind==='maze'){
    const {n,cells:grid}=await visibleGrid(page)
    const from=grid.findIndex(c=>c.given&&c.col===0)
    await mazeSwipe(page,board,[from,mazeNeighbours(grid,n,from)[0]])
    await expect(board.locator('.maze-link:visible')).toHaveCount(2)
  }else await enabled.first().click()
  if(['pegSolitaire','towerOfHanoi','waterJugs'].includes(kind)){
    if(!await page.getByRole('button',{name:/^Undo/}).isEnabled())await board.locator('button.destination:enabled').first().click()
  } else if(['sudoku','futoshiki','latinSquare','magicSquare','knightsTour','skyscrapers','kropki','jigsawSudoku','sumCages','cageMath'].includes(kind)) {
    await page.getByRole('button',{name:'Enter 1',exact:true}).click()
  }
  await expect(page.getByRole('button',{name:/^Undo/})).toBeEnabled()
  await page.screenshot({path:testInfo.outputPath(kind+'-active.png'),fullPage:true})
  await page.getByRole('button',{name:/^Undo/}).click()
  expect(await cells.allTextContents()).toEqual(before)
  await page.reload()
  await expect(board).toHaveAttribute('data-kind',kind,{timeout:30000})
  await expect(page.getByRole('button',{name:'Resume'})).toBeEnabled()
  await page.getByRole('button',{name:'Resume'}).click()
  expect(await cells.allTextContents()).toEqual(before)
})

test.describe('Japanese region names',()=>{
  test.use({locale:'ja-JP'})
  test('native clearance naming is applied before selecting a board',async({page})=>{
    await page.goto('/')
    await readyAtlas(page)
    await expect(page.getByRole('heading',{name:'Atlas',exact:true})).toBeVisible()
    const catalogue=await openCatalogue(page)
    await expect(catalogue.getByRole('button',{name:'Number Place planet',exact:true})).toBeVisible()
    await expect(catalogue.getByRole('button',{name:'Jigsaw Number Place planet',exact:true})).toBeVisible()
    await catalogue.getByRole('button',{name:'Number Place planet',exact:true}).click()
    await page.locator('#quickGameDialog').getByRole('button',{name:'Lunar',exact:true}).click()
    await expect(page.getByRole('heading',{name:'Number Place',exact:true})).toBeVisible()
    await expect(page.getByRole('dialog',{name:'How to play Number Place',exact:true})).toBeVisible()
  })
})

test('water jugs: solve from visible amounts, target and capacities',async({page})=>{
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page,'waterJugs')
  await page.getByRole('button',{name:'Got it'}).click()
  const jugs=page.getByRole('button',{name:/^Jug /})
  const labels=await jugs.evaluateAll(nodes=>nodes.map(n=>n.getAttribute('aria-label')))
  const fields=labels.map(s=>s.match(/^Jug (\d+), (\d+) of (\d+), target (\d+)$/).slice(1).map(Number))
  const start=fields.map(v=>v[1]), capacity=fields.map(v=>v[2]), target=fields.map(v=>v[3])
  const queue=[[start,[]]], seen=new Set([start.join(',')])
  let solved=null
  for(let index=0;index<queue.length;index++){
    const [water,path]=queue[index]
    if(water.every((n,i)=>n===target[i])){solved=path;break}
    for(let from=0;from<3;from++)for(let to=0;to<3;to++){
      if(from===to)continue
      const amount=Math.min(water[from],capacity[to]-water[to])
      if(!amount)continue
      const next=[...water];next[from]-=amount;next[to]+=amount
      const key=next.join(',')
      if(!seen.has(key)){seen.add(key);queue.push([next,[...path,[from,to]]])}
    }
  }
  expect(solved).not.toBeNull()
  for(const [from,to] of solved){await jugs.nth(from).click();await jugs.nth(to).click()}
  await expect(page.getByRole('status').filter({hasText:'Puzzle solved!'})).toBeVisible()
  await expect(page.locator('#record')).toContainText('Solved 1')
})

test('Today uses the shared daily slate, locks later tiers and parks attempts without paying twice',async({page},testInfo)=>{
  await page.clock.install({time:new Date('2026-12-25T12:00:00Z')})
  await page.goto('/')
  await readyAtlas(page)
  await page.getByRole('button',{name:'Today',exact:true}).click()
  await assertDailyDate(page,'2026-12-25')
  await expect(page.getByRole('button',{name:'Solar difficulty'})).toHaveAttribute('aria-description','Locked, preview only')
  const cards=page.locator('#dailyCards').getByRole('button')
  await expect(cards).toHaveCount(5)
  await page.screenshot({path:testInfo.outputPath('today.png'),fullPage:true})
  const firstName=await cards.first().getAttribute('aria-label')
  await cards.first().click()
  await page.getByRole('button',{name:'Got it'}).click()
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
  await expect(page.getByRole('heading',{name:firstName,exact:true})).toBeVisible()
  await page.getByRole('button',{name:'Back to puzzles'}).click()
  await expect(cards).toHaveCount(5)
  const saved=page.getByRole('region',{name:'Saved puzzles'}).getByRole('button')
  await expect(saved).toHaveCount(1)
  await page.reload()
  await expect(saved).toHaveCount(1,{timeout:30000})
  await saved.click()
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
  await expect(page.getByRole('heading',{name:firstName,exact:true})).toBeVisible()
  await expect(page.getByRole('group',{name:firstName+' board'})).toBeVisible()
  await page.getByRole('button',{name:'Back to puzzles'}).click()
  await expect(page.locator('#dailyRewards')).toContainText('Stardust 0')
  await page.getByRole('button',{name:'Atlas',exact:true}).click()
  await readyAtlas(page)
  await expect(saved).toHaveCount(1)
})

test.describe('Installable offline shell',()=>{
  test.use({serviceWorkers:'allow'})
  test('reloads, starts a real local puzzle and preserves progress without network',async({page,context})=>{
    await page.goto('/?seed=42')
    await readyAtlas(page)
    const manifest=await page.request.get('/manifest.webmanifest')
    expect(manifest.ok()).toBe(true)
    expect((await manifest.json()).display).toBe('standalone')
    await expect.poll(()=>page.evaluate(()=>!!navigator.serviceWorker.controller),{timeout:30000}).toBe(true)
    await context.setOffline(true)
    await page.reload()
    await readyAtlas(page)
    await startFree(page)
    await page.getByRole('button',{name:'Got it'}).click()
    await page.getByRole('button',{name:/^Row \d+, column \d+, empty$/}).first().click()
    await page.getByRole('button',{name:'Enter 1',exact:true}).click()
    await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
    await page.reload()
    await expect(page.getByRole('button',{name:'Resume'})).toBeEnabled({timeout:30000})
    await page.getByRole('button',{name:'Resume'}).click()
    await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
    await expect(page.getByRole('button',{name:'Undo',exact:true})).toBeEnabled()
    await context.setOffline(false)
  })
})

test('one real pointer drag paints a grouped nonogram stroke and one Undo removes it',async({page})=>{
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page,'nonogram')
  await page.getByRole('button',{name:'Got it'}).click()
  const board=page.getByRole('group',{name:'Nonogram board'})
  const cells=board.getByRole('button')
  await expect(cells.nth(0)).toBeEnabled();await expect(cells.nth(1)).toBeEnabled()
  const a=await cells.nth(0).boundingBox(),b=await cells.nth(1).boundingBox()
  await page.mouse.move(a.x+a.width/2,a.y+a.height/2)
  await page.mouse.down()
  await page.mouse.move(b.x+b.width/2,b.y+b.height/2,{steps:8})
  await page.mouse.up()
  await expect(cells.nth(0)).toHaveClass(/filled/)
  await expect(cells.nth(1)).toHaveClass(/filled/)
  await page.getByRole('button',{name:'Undo',exact:true}).click()
  await expect(board.locator('.filled')).toHaveCount(0)
})
function mazeNeighbours(cells,n,i){
  const dest=[i>=n?i-n:null,i%n<n-1?i+1:null,i<n*(n-1)?i+n:null,i%n>0?i-1:null]
  return dest.filter((j,k)=>j!=null&&cells[i].sides[k].includes('transparent'))
}
function mazeRoute(cells,n){
  const start=cells.findIndex(c=>c.given&&c.col===0),end=cells.findIndex(c=>c.given&&c.col===n-1)
  const queue=[[start]],seen=new Set([start])
  for(const path of queue){
    const i=path.at(-1);if(i===end)return path
    for(const j of mazeNeighbours(cells,n,i))if(!seen.has(j)){seen.add(j);queue.push([...path,j])}
  }
  throw Error('No visible Maze route')
}
async function mazeCenter(board,i){
  const rect=await board.locator('button[data-cell="'+i+'"]').boundingBox()
  expect(rect).not.toBeNull()
  return {x:rect.x+rect.width/2,y:rect.y+rect.height/2}
}
async function mazeSwipe(page,board,path){
  const points=await Promise.all(path.map(i=>mazeCenter(board,i)))
  await page.mouse.move(points[0].x,points[0].y);await page.mouse.down()
  for(const p of points.slice(1))await page.mouse.move(p.x,p.y,{steps:4})
  await page.mouse.up()
}
test('Maze real strokes and taps use literal edges and actual removal penalties',async({page})=>{
  await page.goto('/?seed=42');await readyAtlas(page);await startFree(page,'maze')
  await page.getByRole('button',{name:'Got it'}).click()
  const {board,n,cells}=await visibleGrid(page),undo=page.getByRole('button',{name:/^Undo/})
  const j=cells.findIndex((_,i)=>mazeNeighbours(cells,n,i).length>=3)
  const [a,b,c]=mazeNeighbours(cells,n,j)
  const edge=(x,y)=>board.locator('[data-maze-edge="'+Math.min(x,y)+'-'+Math.max(x,y)+'"]:visible')
  const x=await mazeCenter(board,j),y=await mazeCenter(board,c)
  await page.mouse.click((x.x+y.x)/2,(x.y+y.y)/2)
  await expect(undo).toBeDisabled();await expect(page.locator('#clock')).toHaveText('0:00')
  const aa=await mazeCenter(board,a),bb=await mazeCenter(board,b)
  await page.mouse.move(aa.x,aa.y);await page.mouse.down()
  await page.mouse.move(x.x,x.y,{steps:4});await page.mouse.move(bb.x,bb.y,{steps:4})
  await expect(board.locator('.maze-preview:visible')).toHaveCount(4)
  await expect(undo).toBeDisabled();await expect(page.locator('#clock')).toHaveText('0:00')
  await page.mouse.up()
  await expect(board.locator('.maze-preview')).toHaveCount(0)
  await expect(edge(a,j)).toHaveCount(2);await expect(edge(j,b)).toHaveCount(2)
  await mazeSwipe(page,board,[b,j,a]);await expect(board.locator('.maze-link:visible')).toHaveCount(4)
  await mazeSwipe(page,board,[a,j,c]);await expect(board.locator('.maze-link:visible')).toHaveCount(6)
  await page.mouse.click((x.x+y.x)/2,(x.y+y.y)/2)
  await expect(edge(j,c)).toHaveCount(0);await expect(undo).toHaveAccessibleName('Undo')
  await undo.click();await expect(edge(j,c)).toHaveCount(2);await expect(undo).toHaveAccessibleName('Undo +1s')
  await undo.click();await expect(edge(j,c)).toHaveCount(0);await expect(undo).toHaveAccessibleName('Undo +5s')
  await undo.click();await expect(board.locator('.maze-link:visible')).toHaveCount(0)
  await page.reload();await page.getByRole('button',{name:'Resume'}).click()
  const start=mazeRoute(cells,n)[0],to=mazeNeighbours(cells,n,start)[0]
  const first=board.locator('button[data-cell="'+start+'"]')
  await first.focus();await first.press('Enter')
  const direction=to-start===1?'east':to-start===-1?'west':to-start===n?'south':'north'
  await page.getByRole('button',{name:'Draw '+direction,exact:true}).click()
  await expect(edge(start,to)).toHaveCount(2)
  await expect(undo).toHaveAccessibleName('Undo +4s')
  // Pause from the real keyboard control while a pointer stroke is active; its
  // old preview must not survive and release must not mutate the paused attempt.
  await page.mouse.move(aa.x,aa.y);await page.mouse.down();await page.mouse.move(bb.x,bb.y,{steps:4})
  const pause=page.getByRole('button',{name:'Pause',exact:true})
  await pause.focus();await pause.press('Enter')
  await page.mouse.up()
  await expect(page.getByRole('button',{name:'Resume'})).toBeEnabled()
  await expect(board.locator('.maze-preview')).toHaveCount(0)
  await page.getByRole('button',{name:'Resume'}).click()
  await expect(edge(start,to)).toHaveCount(2)
  await expect(undo).toHaveAccessibleName('Undo +4s')
})

test('a selected peg can be deselected and another source selected before a legal move',async({page})=>{
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page,'towerOfHanoi')
  await page.getByRole('button',{name:'Got it'}).click()
  const board=page.locator('#board'),source=board.locator('button:enabled').first()
  await source.click()
  await expect(board.locator('.selected')).toHaveCount(1)
  await board.locator('button.selected').click()
  await expect(board.locator('.selected')).toHaveCount(0)
  await board.locator('button:enabled').last().click()
  await expect(board.locator('.selected')).toHaveCount(1)
  await board.locator('button.destination:enabled').first().click()
  await expect(page.getByRole('button',{name:'Undo',exact:true})).toBeEnabled()
})

test('real previous-schema local save upgrades without losing paid attempt, board or undo',async({page})=>{
  const fixture=JSON.parse(readFileSync(new URL('./fixtures/web-save-v1.json',import.meta.url),'utf8'))
  await page.clock.install({time:new Date(1798171200000)})
  // An actual older WASM-produced save, not a shortcut for an in-game action.
  await page.addInitScript(save=>{if(!localStorage.getItem('logiverse.web.v1'))localStorage.setItem('logiverse.web.v1',save)},fixture.save)
  await page.goto('/')
  await expect(page.getByRole('button',{name:'Resume',exact:true})).toBeEnabled({timeout:30000})
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
  await page.getByRole('button',{name:'Resume',exact:true}).click()
  await expect(page.getByRole('button',{name:'Row 1, column 2, 1',exact:true})).toBeVisible()
  await expect(page.getByRole('button',{name:'Undo',exact:true})).toBeEnabled()
  await page.getByRole('button',{name:'Undo',exact:true}).click()
  await expect(page.getByRole('button',{name:'Row 1, column 2, empty',exact:true})).toBeVisible()
  expect(await page.evaluate(()=>JSON.parse(localStorage.getItem('logiverse.web.v1')).schema)).toBe(4)
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
})

test.describe('Versioned offline fallback',()=>{
  test.use({serviceWorkers:'allow'})
  test('an evicted runtime asset rejects newer network bytes, then restores the old save',async({page})=>{
    await page.goto('/?seed=42')
    await readyAtlas(page)
    await expect.poll(()=>page.evaluate(()=>!!navigator.serviceWorker.controller),{timeout:30000}).toBe(true)
    await startFree(page)
    await page.getByRole('button',{name:'Got it'}).click()
    const cell=page.getByRole('button',{name:/^Row \d+, column \d+, empty$/}).first()
    const label=(await cell.getAttribute('aria-label')).replace('empty','1')
    await cell.click()
    await page.getByRole('button',{name:'Enter 1',exact:true}).click()
    await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
    // Technical fault injection: evict a cached executable, not any game data.
    const evicted=await page.evaluate(async()=>{
      const url=new URL('./app.js',location.href).href
      for(const name of await caches.keys()){
        if(!name.startsWith('logiverse-preview-'))continue
        const cache=await caches.open(name)
        if(await cache.match(url))return cache.delete(url)
      }
      return false
    })
    expect(evicted).toBe(true)
    const path=new URL('./dist/app.js',import.meta.url), original=readFileSync(path)
    try{
      // Simulate a newer deployment at the canonical runtime URL.
      writeFileSync(path,'export {} // Different version of app.js\n')
      await page.reload()
      await expect(page.getByRole('status').filter({hasText:'This preview version is incomplete'})).toBeVisible({timeout:15000})
    }finally{writeFileSync(path,original)}
    await page.reload()
    await expect(page.getByRole('button',{name:'Resume',exact:true})).toBeEnabled({timeout:30000})
    await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
    await page.getByRole('button',{name:'Resume',exact:true}).click()
    await expect(page.getByRole('button',{name:label,exact:true})).toBeVisible()
    await expect(page.getByRole('button',{name:'Undo',exact:true})).toBeEnabled()
  })
})
async function solveVisibleSudoku(page){
  const cells=page.getByRole('button',{name:/^Row \d+, column \d+, /})
  await expect(cells).toHaveCount(81)
  const labels=await cells.evaluateAll(nodes=>nodes.map(n=>n.getAttribute('aria-label')))
  const grid=labels.map(l=>Number(l.match(/given (\d+)$/)?.[1]??0)),solution=[...grid]
  expect(solve(solution)).toBe(true)
  for(const i of grid.map((n,i)=>n===0?i:-1).filter(i=>i>=0)){
    await page.getByRole('button',{name:`Row ${Math.floor(i/9)+1}, column ${i%9+1}, empty`,exact:true}).click()
    await page.getByRole('button',{name:`Enter ${solution[i]}`,exact:true}).click()
  }
  await expect(page.locator('#status')).toHaveText('Puzzle solved!')
}
test('real World level and untimed journey landing follow prior difficulty and genuine solves',async({page},testInfo)=>{
  await page.goto('/?seed=42')
  await readyAtlas(page)
  const explore=page.getByRole('button',{name:'Atlas',exact:true})
  await expect(page.getByRole('navigation',{name:'Modes'}).getByRole('button',{name:'Worlds',exact:true})).toHaveCount(0)
  await expect(page.getByRole('region',{name:'Free Play'})).toBeVisible()
  await expect(page.getByRole('region',{name:'Worlds'})).toBeVisible()
  await expect(page.getByRole('button',{name:'From Indiana to Tokyo',exact:true})).toHaveAccessibleDescription(/.+; 0 of \d+ puzzles solved/)
  await page.getByRole('button',{name:'From Indiana to Tokyo',exact:true}).click()
  await expect(explore).toHaveAttribute('aria-pressed','true')
  await expect(page.getByRole('button',{name:'Level 1 · Sudoku · Solar',exact:true})).toBeDisabled()
  await page.getByRole('button',{name:'Atlas',exact:true}).click()
  await startFree(page)
  await page.getByRole('button',{name:'Got it'}).click()
  await solveVisibleSudoku(page)
  await explore.click()
  await page.getByRole('button',{name:'From Indiana to Tokyo',exact:true}).click()
  await page.screenshot({path:testInfo.outputPath('worlds.png'),fullPage:true})
  await page.getByRole('button',{name:'Level 1 · Sudoku · Solar',exact:true}).click()
  await solveVisibleSudoku(page)
  await expect(page.getByRole('region',{name:'Free Play'})).toBeVisible()
  await expect(page.getByRole('button',{name:'Level 2 · Sudoku · Solar',exact:true})).toBeEnabled()
  await page.reload()
  await expect(page.getByRole('button',{name:'Level 2 · Sudoku · Solar',exact:true})).toBeEnabled({timeout:30000})
  await expect(explore).toHaveAttribute('aria-pressed','true')
  await page.getByRole('button',{name:'Inception',exact:true}).click()
  await expect(page.getByRole('region',{name:'Landing sites'})).toBeHidden()
  await page.getByRole('button',{name:/^Sudoku · 0\/5/}).click()
  await page.screenshot({path:testInfo.outputPath('inception.png'),fullPage:true})
  await page.getByRole('button',{name:'Level 1 · Sudoku · Solar',exact:true}).click()
  await expect(page.getByLabel('Time')).toBeHidden()
  await expect(page.getByRole('button',{name:'Resume',exact:true})).toHaveCount(0)
  await solveVisibleSudoku(page)
  await expect(page.locator('#journeyProgress')).toContainText('1/')
  await expect(page.getByRole('region',{name:'Hall of Fame'})).toContainText('Fragment 1')
  await expect(page.getByLabel('Photon Core')).toHaveText('7/10')
})
test('real local weekly League practice releases five slots, offers retries and never awards rank or photons',async({page},testInfo)=>{
  await page.clock.install({time:new Date('2027-02-08T12:00:00Z')})
  await page.goto('/')
  await readyAtlas(page)
  await page.getByRole('button',{name:'League practice',exact:true}).click()
  await expect(page.getByText(/Local practice only/)).toBeVisible()
  await expect(page.getByRole('combobox',{name:'Practice league',exact:true})).toHaveValue('1')
  await expect(page.locator('#practiceCards').getByRole('button')).toHaveCount(5)
  await expect(page.locator('#practiceCards').getByRole('button').and(page.locator('[data-state=locked]'))).toHaveCount(4)
  const nodes=page.locator('#practiceCards').getByRole('button')
  const locked=nodes.and(page.locator('[data-state=locked]')).first()
  await locked.click()
  await expect(locked).toHaveAttribute('aria-pressed','true')
  await expect(page.locator('#practiceDetail')).toContainText('Opens')
  await expect(page.locator('#practiceDetail').getByRole('button')).toHaveCount(0)
  await page.getByRole('button',{name:'Inspect Sudoku'}).click()
  await expect(page.getByRole('img',{name:'4 of 4 attempts remaining'})).toBeVisible()
  await expect(page.getByLabel(/Reference time/)).toBeVisible()
  await page.getByRole('button',{name:'League deadline'}).click()
  await expect(page.getByRole('dialog',{name:'League week closes'})).toBeVisible()
  await page.getByRole('dialog',{name:'League week closes'}).getByRole('button',{name:'Done'}).click()
  const points=await nodes.evaluateAll(nodes=>nodes.map(n=>({x:n.getBoundingClientRect().x,y:n.getBoundingClientRect().y})))
  expect(new Set(points.map(p=>p.y)).size).toBeGreaterThan(2)
  const hud=await page.getByRole('button',{name:'Photons',exact:true}).boundingBox(),orbit=await page.locator('#leagueTiles').boundingBox()
  expect(hud.y+hud.height).toBeLessThanOrEqual(orbit.y)
  await page.screenshot({path:testInfo.outputPath('league-practice.png'),fullPage:true})
  await page.getByRole('button',{name:'Practice Sudoku',exact:true}).click()
  await expect(page.getByLabel('Photon Core')).toHaveText('10/10')
  await expect(page.getByRole('button',{name:/^Hint/})).toHaveCount(0)
  await expect(page.getByRole('button',{name:'Check · 1',exact:true})).toHaveCount(0)
  await expect(page.getByRole('button',{name:'Restart puzzle',exact:true})).toHaveCount(0)
  await expect(page.locator('#boardInfo')).toContainText('Reference')
  await solveVisibleSudoku(page)
  await expect(page.locator('#record')).toContainText('Solved 0')
  expect(Number(await page.locator('#practiceScore strong').innerText())).toBeGreaterThan(0)
  await expect(page.getByLabel('Photon Core')).toHaveText('10/10')
  await expect(page.getByRole('img',{name:'3 of 4 attempts remaining'})).toBeVisible()
  await page.getByRole('button',{name:'Practice Sudoku',exact:true}).click()
  await expect(page.getByLabel('Photon Core')).toHaveText('10/10')
  await expect(page.getByRole('button',{name:'Restart puzzle',exact:true})).toHaveCount(0)
  await page.getByRole('button',{name:'Back to puzzles',exact:true}).click()
  const retryNode=page.getByRole('button',{name:'Inspect Sudoku',exact:true})
  await expect(retryNode).toHaveAttribute('data-state','open-attempt')
  await expect(page.locator('#practiceDetail')).toContainText('Open retry')
  await expect(page.getByRole('img',{name:'2 of 4 attempts remaining'})).toBeVisible()
  await expect(page.getByRole('button',{name:'Resume selected Sudoku',exact:true})).toBeVisible()
})

for(const zone of ['UTC','Asia/Kolkata','America/Los_Angeles','Europe/Berlin']){
  test('League dates use local time, with unchanged UTC release · '+zone,async({browser})=>{
    const context=await browser.newContext({timezoneId:zone,locale:'en-US',viewport:{width:390,height:844}})
    try{
      const page=await context.newPage()
      await page.clock.install({time:new Date('2027-03-08T00:00:01Z')})
      await page.goto('http://127.0.0.1:4173/')
      await readyAtlas(page)
      await page.getByRole('button',{name:'League practice',exact:true}).click()
      const nodes=page.locator('#practiceCards').getByRole('button')
      await expect(nodes).toHaveCount(5)
      await expect(nodes.and(page.locator('[data-state=locked]'))).toHaveCount(4)
      const format=new Intl.DateTimeFormat('en-US',{timeZone:zone,weekday:'short',month:'short',day:'numeric',hour:'numeric',minute:'2-digit'})
      const release=format.format(new Date('2027-03-09T00:00:00Z'))
      await nodes.nth(1).click()
      await expect(page.locator('#practiceDetail')).toContainText('Opens '+release)
      const deadline=format.format(new Date('2027-03-15T00:00:00Z'))
      await page.getByRole('button',{name:'League deadline'}).click()
      await expect(page.getByRole('dialog',{name:'League week closes'})).toContainText(deadline)
    }finally{await context.close()}
  })
}

test('practice clock continues when board is hidden or parked, and expired saved attempt cannot resume',async({page})=>{
  await page.clock.install({time:new Date('2027-02-08T12:00:00Z')})
  await page.goto('/')
  await readyAtlas(page)
  await page.getByRole('button',{name:'League practice',exact:true}).click()
  const sudoku=page.getByRole('button',{name:'Practice Sudoku',exact:true})
  await expect(sudoku).toHaveAccessibleDescription(/Lunar.*100 pts.*4 attempts left/)
  await page.getByText('Practice rules',{exact:true}).click()
  await expect(page.getByText(/80% time and 20% move efficiency/)).toBeVisible()
  await sudoku.click()
  await page.getByRole('button',{name:'Pause',exact:true}).click()
  await expect(page.locator('#pausedOverlay')).toHaveText('Board hidden · clock running')
  await page.clock.fastForward(62_000)
  const clock=page.getByLabel('Time',{exact:true})
  const seconds=async()=>{const [m,s]=(await clock.innerText()).split(':').map(Number);return m*60+s}
  expect(await seconds()).toBeGreaterThanOrEqual(62)
  await page.getByRole('button',{name:'Back to puzzles',exact:true}).click()
  const parked=page.getByRole('button',{name:/^Resume Sudoku/})
  await expect(parked).toBeVisible()
  await page.clock.fastForward(65_000)
  await page.getByRole('button',{name:'Inspect Sudoku',exact:true}).click()
  const selectedResume=page.getByRole('button',{name:'Resume selected Sudoku',exact:true})
  await expect(selectedResume).toBeEnabled()
  await selectedResume.click()
  await expect(page.getByRole('button',{name:'Resume',exact:true})).toBeEnabled()
  expect(await seconds()).toBeGreaterThanOrEqual(127)
  await page.getByRole('button',{name:'Back to puzzles',exact:true}).click()
  await expect(parked).toBeVisible()
  await page.clock.setSystemTime(new Date('2027-02-15T00:00:01Z'))
  await parked.click()
  await expect(page.locator('#status')).toContainText('practice week ended')
  await expect(parked).toHaveCount(0)
  await expect(page.locator('#practiceScore strong')).toHaveText('0.00')
  await expect(page.getByLabel('Photon Core')).toHaveText('10/10')
})

test('idle practice menu releases weekday slots and removes expired parked attempts at UTC rollover',async({page})=>{
  await page.clock.install({time:new Date('2027-02-08T12:00:00Z')})
  await page.goto('/')
  await readyAtlas(page)
  await page.getByRole('button',{name:'League practice',exact:true}).click()
  const unreleased=page.locator('#practiceCards').getByRole('button').and(page.locator('[data-state=locked]'))
  await expect(unreleased).toHaveCount(4)
  await page.clock.setSystemTime(new Date('2027-02-09T00:00:01Z'))
  await page.clock.fastForward(61_000)
  await expect(unreleased).toHaveCount(3)
  await page.getByRole('button',{name:'Practice Sudoku',exact:true}).click()
  await page.getByRole('button',{name:'Back to puzzles',exact:true}).click()
  const parked=page.getByRole('button',{name:/^Resume Sudoku/})
  await expect(parked).toBeVisible()
  // No click, navigation or reload after rollover: the normal idle task
  // must publish the pruned resume list and next week's practice menu.
  await page.clock.setSystemTime(new Date('2027-02-15T00:00:01Z'))
  await page.clock.fastForward(61_000)
  await expect(parked).toHaveCount(0)
  await expect(page.locator('#status')).toContainText('practice week ended')
  await expect(unreleased).toHaveCount(4)
  await expect(page.locator('#practiceScore strong')).toHaveText('0.00')
  await expect(page.getByLabel('Photon Core')).toHaveText('10/10')
})

test('active practice board rejects the first attempted edit after UTC week cutoff',async({page})=>{
  await page.clock.install({time:new Date('2027-02-08T12:00:00Z')})
  await page.goto('/')
  await readyAtlas(page)
  await page.getByRole('button',{name:'League practice',exact:true}).click()
  await page.getByRole('button',{name:'Practice Sudoku',exact:true}).click()
  await page.getByRole('button',{name:/^Row \d+, column \d+, empty$/}).first().click()
  await page.clock.setSystemTime(new Date('2027-02-15T00:00:01Z'))
  await page.getByRole('button',{name:'Enter 1',exact:true}).click()
  await expect(page.locator('#status')).toContainText('practice week ended')
  await expect(page.getByRole('group',{name:'Sudoku board'})).not.toBeVisible()
  await expect(page.getByRole('region',{name:'League practice'})).toBeVisible()
  await expect(page.locator('#practiceScore strong')).toHaveText('0.00')
  await expect(page.locator('#record')).toContainText('Solved 0')
  await expect(page.getByLabel('Photon Core')).toHaveText('10/10')
  await expect(page.getByRole('button',{name:/^Resume Sudoku/})).toHaveCount(0)
})

test('active compact Nonogram has readable clues and a dominant board without horizontal overflow',async({page},testInfo)=>{
  await page.setViewportSize({width:320,height:568})
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page,'nonogram')
  await page.getByRole('button',{name:'Got it'}).click()
  const board=page.getByRole('group',{name:'Nonogram board'})
  await board.getByRole('button').first().click()
  await expect(page.getByRole('button',{name:'Pause',exact:true})).toBeEnabled()
  await expect(board.locator('.edge-clue')).toHaveCount(10)
  for(const clue of await board.locator('.edge-clue').all())await expect(clue).toBeVisible()
  const box=await board.boundingBox()
  expect(box.width).toBeGreaterThan(240)
  expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true)
  await expect(page.getByRole('region',{name:'Free Play',exact:true})).toBeHidden()
  await expect(page.getByRole('button',{name:'Fill',exact:true})).toBeVisible()
  await page.screenshot({path:testInfo.outputPath('compact-nonogram-active.png'),fullPage:true})
})
test('tablet landscape Shape Fit keeps board leading and top/bottom controls trailing, with paint contrast',async({page},testInfo)=>{
  await page.setViewportSize({width:1024,height:768})
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page,'shapeFit')
  await page.getByRole('button',{name:'Got it'}).click()
  const shape=page.getByRole('button',{name:'Piece 1',exact:true})
  const before=await shape.locator('.tile').evaluateAll(tiles=>tiles.map(t=>[t.style.gridRow,t.style.gridColumn]))
  await page.getByRole('button',{name:'Rotate piece',exact:true}).click()
  expect(await shape.locator('.tile').evaluateAll(tiles=>tiles.map(t=>[t.style.gridRow,t.style.gridColumn]))).not.toEqual(before)
  const board=page.getByRole('group',{name:'Shape Fit board'})
  const cell=board.locator('button:enabled').first()
  await cell.click()
  await expect(page.getByRole('button',{name:'Pause',exact:true})).toBeEnabled()
  const [bb,tt,bt]=await Promise.all([board.boundingBox(),page.locator('#gameTopControls').boundingBox(),page.locator('#gameBottomControls').boundingBox()])
  expect(bb.x+bb.width).toBeLessThan(tt.x)
  expect(bb.x+bb.width).toBeLessThan(bt.x)
  expect(tt.y).toBeLessThan(bt.y)
  expect(bb.width).toBeGreaterThan(400)
  const contrast=await cell.evaluate(el=>{
    const luminance=rgb=>{const c=rgb.match(/[0-9.]+/g).slice(0,3).map(x=>Number(x)/255).map(x=>x<=.04045?x/12.92:((x+.055)/1.055)**2.4);return .2126*c[0]+.7152*c[1]+.0722*c[2]}
    const styles=getComputedStyle(el),a=luminance(styles.color),b=luminance(styles.backgroundColor)
    return (Math.max(a,b)+.05)/(Math.min(a,b)+.05)
  })
  expect(contrast).toBeGreaterThanOrEqual(4.5)
  await page.screenshot({path:testInfo.outputPath('tablet-landscape-shape-active.png'),fullPage:true})
})
test('short landscape keeps Sudoku board and play controls usable without horizontal overflow',async({page},testInfo)=>{
  await page.setViewportSize({width:844,height:390})
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page)
  await page.getByRole('button',{name:'Got it'}).click()
  await page.getByRole('button',{name:/^Row \d+, column \d+, empty$/}).first().click()
  await page.getByRole('button',{name:'Enter 1',exact:true}).click()
  await expect(page.getByRole('button',{name:'Pause',exact:true})).toBeEnabled()
  const board=page.getByRole('group',{name:'Sudoku board'})
  const [bb,bt]=await Promise.all([board.boundingBox(),page.locator('#gameBottomControls').boundingBox()])
  expect(bb.x+bb.width).toBeLessThan(bt.x)
  expect(bb.width).toBeGreaterThan(200)
  expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth)).toBe(true)
  await page.screenshot({path:testInfo.outputPath('short-landscape-sudoku-active.png'),fullPage:true})
})

test('Profile earns native achievements from an actual solve, retains records and settings after reload',async({page},testInfo)=>{
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await page.getByRole('button',{name:'Profile',exact:true}).click()
  await expect(page.getByRole('region',{name:'Profile',exact:true})).toBeVisible()
  await page.getByText('Achievements · 0/',{exact:false}).click()
  await expect(page.getByLabel('First Light, not yet earned')).toBeVisible()
  await page.getByRole('combobox',{name:'Achievement category',exact:true}).selectOption('Leagues')
  await expect(page.getByLabel('Promoted, native ranked League only',{exact:true})).toBeVisible()
  await page.getByRole('combobox',{name:'Achievement category',exact:true}).selectOption('Puzzles')
  await page.getByRole('button',{name:'Atlas',exact:true}).click()
  await startFree(page)
  await page.getByRole('button',{name:'Got it'}).click()
  await solveVisibleSudoku(page)
  await page.getByRole('button',{name:'Profile',exact:true}).click()
  await expect(page.getByLabel('First Light, earned',{exact:true})).toBeVisible()
  await page.getByText('Sudoku · 1/5',{exact:true}).click()
  await expect(page.locator('[data-kind=sudoku].recordCard')).toContainText('1 solve')
  await expect(page.locator('[data-kind=sudoku].recordCard')).toContainText(/\d+s/)
  await page.getByText('Settings',{exact:true}).click()
  await page.getByRole('checkbox',{name:'Reduce animations'}).check()
  await expect(page.locator('html')).toHaveAttribute('data-reduce-motion','true')
  await page.screenshot({path:testInfo.outputPath('profile-records.png'),fullPage:true})
  await page.reload()
  await expect(page.getByRole('region',{name:'Profile',exact:true})).toBeVisible({timeout:30000})
  await page.getByText('Settings',{exact:true}).click()
  await expect(page.getByRole('checkbox',{name:'Reduce animations'})).toBeChecked()
  await page.getByText('Achievements · ',{exact:false}).click()
  await expect(page.getByLabel('First Light, earned',{exact:true})).toBeVisible()
})
test('Day streak is accessible while playing, real calendar routes available days and local sky is navigable',async({page},testInfo)=>{
  await page.clock.install({time:new Date('2026-12-28T12:00:00Z')})
  await page.setViewportSize({width:320,height:568})
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page)
  await page.getByRole('button',{name:'Got it'}).click()
  await page.getByRole('button',{name:/^Row \d+, column \d+, empty$/}).first().click()
  await page.getByRole('button',{name:'Enter 1',exact:true}).click()
  await page.getByRole('button',{name:'Day streak',exact:true}).click()
  const dialog=page.getByRole('dialog',{name:'Day streak',exact:true})
  await expect(dialog).toBeVisible()
  await expect(dialog.getByText('0 Stars',{exact:true})).toBeVisible()
  await expect(dialog.getByRole('button',{name:'2026-12-28 · today',exact:true})).toBeEnabled()
  await page.screenshot({path:testInfo.outputPath('streak-calendar-compact.png'),fullPage:true})
  await dialog.getByRole('button',{name:'Your Sky',exact:true}).click()
  const sky=page.getByRole('dialog',{name:'Your Sky',exact:true})
  await expect(sky).toBeVisible()
  await expect(sky.getByRole('group',{name:'Local sky'})).toBeVisible()
  const initial=await page.locator('#skyScene .skySpot').evaluateAll(nodes=>nodes.map(n=>n.style.left))
  await sky.getByRole('button',{name:'Look right',exact:true}).click()
  expect(await page.locator('#skyScene .skySpot').evaluateAll(nodes=>nodes.map(n=>n.style.left))).not.toEqual(initial)
  await page.screenshot({path:testInfo.outputPath('local-sky-compact.png'),fullPage:true})
  await sky.getByRole('button',{name:'Day streak',exact:true}).click()
  await dialog.getByRole('button',{name:'2026-12-28 · today',exact:true}).click()
  await expect(dialog).toBeHidden()
  await assertDailyDate(page,'2026-12-28')
  await expect(page.getByRole('region',{name:'Saved puzzles'}).getByRole('button')).toHaveCount(1)
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
})

// Independent test-only solvers. All inputs are read from the currently rendered, visible board;
// the tests never read a save, the WASM response, the puzzle solution, or issue a bridge command.
const range=n=>Array.from({length:n},(_,i)=>i)
const neighbours=(i,n)=>[i>=n?i-n:null,i%n<n-1?i+1:null,i<n*(n-1)?i+n:null,i%n>0?i-1:null].filter(x=>x!=null)
const dist=(a,b,n)=>[Math.abs(Math.floor(a/n)-Math.floor(b/n)),Math.abs(a%n-b%n)]
const knight=(a,b,n)=>dist(a,b,n).reduce((x,y)=>x*y,1)===2
const sum=a=>a.reduce((x,y)=>x+y,0)
function searchBoard(start,values,valid){
  const grid=[...start]
  function walk(){
    let choice=-1,options=null
    for(let i=0;i<grid.length;i++)if(grid[i]==null){
      const list=values.filter(v=>{grid[i]=v;const ok=valid(grid,i);grid[i]=null;return ok})
      if(!list.length)return false
      if(!options||list.length<options.length){choice=i;options=list;if(list.length===1)break}
    }
    if(choice<0)return valid(grid,-1)
    for(const v of options){grid[choice]=v;if(walk())return true;grid[choice]=null}
    return false
  }
  return walk()?grid:null
}
function breadthFirst(start,finished,transitions,max=100000){
  const queue=[[start,[]]],seen=new Set([start.join(',')])
  for(let i=0;i<queue.length&&i<max;i++){
    const [current,path]=queue[i]
    if(finished(current))return path
    for(const [next,action] of transitions(current)){
      const key=next.join(',');if(seen.has(key))continue
      seen.add(key);queue.push([next,[...path,action]])
    }
  }
  return null
}
async function visibleGrid(page){
  const board=page.locator('#board')
  const kind=await board.getAttribute('data-kind')
  const n=Number(await board.evaluate(el=>el.style.getPropertyValue('--size')))-(kind==='nonogram'?1:kind==='skyscrapers'?2:0)
  const rendered=await board.locator('button.cell:visible').evaluateAll(cells=>cells.map(c=>{
    const label=c.getAttribute('aria-label'),m=label.match(/^Row (\d+), column (\d+), (given )?(empty|-?\d+)/)
    return {label,row:m?+m[1]-1:null,col:m?+m[2]-1:null,given:!!m?.[3],value:m&&m[4]!=='empty'?+m[4]:null,
      sides:['Top','Right','Bottom','Left'].map(s=>c.style['border'+s]),
      shown:c.querySelector('.value')?.textContent??'',cage:c.querySelector('.cage-clue')?.textContent??'',
      region:Number(label.match(/region (\d+)/)?.[1])||null,target:c.classList.contains('target'),
      right:c.querySelector('.relation.right')?.className??'',down:c.querySelector('.relation.down')?.className??'',
      rightSign:c.querySelector('.relation.right')?.textContent??'',downSign:c.querySelector('.relation.down')?.textContent??'',
      wall:c.classList.contains('wall')}
  }))
  const cells=Array(n*n).fill(null)
  for(const c of rendered)if(c.row!=null)cells[c.row*n+c.col]=c
  const clues=await board.locator('.edge-clue:visible').evaluateAll(ns=>ns.map(e=>({label:e.getAttribute('aria-label').split(':')[0],values:[...e.querySelectorAll('.clue-digit')].map(x=>+x.textContent)})))
  const clue=label=>clues.find(x=>x.label===label)?.values??[]
  return {board,kind,n,cells,rendered,clue}
}
function groupsByBorder(cells,n){
  const groups=[],seen=new Set()
  for(const i of range(n*n))if(cells[i]&&!seen.has(i)){
    const group=[i];seen.add(i)
    for(let k=0;k<group.length;k++){
      const x=group[k],adj=[x>=n?x-n:null,x%n<n-1?x+1:null,x<n*(n-1)?x+n:null,x%n>0?x-1:null]
      for(let j=0;j<4;j++){const other=adj[j];if(other!=null&&cells[other]&&!seen.has(other)&&!cells[x].sides[j].startsWith('2px')){seen.add(other);group.push(other)}}
    }
    groups.push(group)
  }
  return groups
}
const bits=(n,mask)=>range(n).map(i=>(mask>>i)&1)
function runLengths(row){const out=[];let count=0;for(const v of [...row,0]){if(v)count++;else if(count){out.push(count);count=0}}return out}
function selectRows(rows,columns,n,finish=()=>true){
  const placed=[]
  function walk(r){
    if(r===n)return finish(placed)
    for(const row of rows[r]){
      const ok=columns.every((options,c)=>options.some(x=>placed.every((p,i)=>x[i]===p[c])&&x[r]===row[c]))
      if(ok){placed.push(row);if(walk(r+1))return true;placed.pop()}
    }
    return false
  }
  return walk(0)?placed.flat():null
}
function visibleSolution(d){
  const {kind,n,cells,clue}=d, start=cells.map(c=>c?.given?c.value:null), nums=range(n).map(x=>x+1)
  const rows=range(n).map(r=>range(n).map(c=>r*n+c)),cols=range(n).map(c=>range(n).map(r=>r*n+c)),lines=[...rows,...cols]
  const unique=a=>a.filter(x=>x!=null).length===new Set(a.filter(x=>x!=null)).size
  if(kind==='nonogram'){
    const patterns=range(2**n).map(m=>bits(n,m))
    const allowed=label=>patterns.filter(p=>runLengths(p).join(',')===clue(label).filter(x=>x!==0).join(','))
    return selectRows(range(n).map(i=>allowed('Row '+(i+1))),range(n).map(i=>allowed('Column '+(i+1))),n)
  }
  if(kind==='takuzu'){
    const options=range(2**n).map(m=>bits(n,m)).filter(r=>sum(r)===n/2&&!r.some((x,i)=>i>=2&&x===r[i-1]&&x===r[i-2]))
    const rowOptions=rows.map(row=>options.filter(p=>row.every((i,j)=>start[i]==null||start[i]===p[j])))
    const colOptions=cols.map(col=>options.filter(p=>col.every((i,j)=>start[i]==null||start[i]===p[j])))
    return selectRows(rowOptions,colOptions,n,p=>unique(p.map(x=>x.join(',')))&&unique(cols.map((_,c)=>p.map(x=>x[c]).join(','))))
  }
  if(kind==='maze'){
    const endpoints=range(n*n).filter(i=>cells[i]?.given)
    const queue=[[endpoints[0]]],seen=new Set(endpoints.slice(0,1))
    for(let k=0;k<queue.length;k++){
      const path=queue[k],i=path.at(-1)
      if(i===endpoints[1])return cells.map((_,x)=>path.includes(x)?1:0)
      const dest=[i>=n?i-n:null,i%n<n-1?i+1:null,i<n*(n-1)?i+n:null,i%n>0?i-1:null]
      for(let j=0;j<4;j++)if(dest[j]!=null&&!seen.has(dest[j])&&cells[i].sides[j].includes('transparent')){seen.add(dest[j]);queue.push([...path,dest[j]])}
    }
    return null
  }
  if(kind==='queens'){
    const chosen=[]
    function place(r){
      if(r===n)return true
      const fixed=rows[r].find(i=>start[i]===1)
      for(const i of fixed==null?rows[r]:[fixed]){
        if(chosen.every(j=>{const [dr,dc]=dist(i,j,n);return dr>0&&dc>0&&dr!==dc})){chosen.push(i);if(place(r+1))return true;chosen.pop()}
      }
      return false
    }
    return place(0)?cells.map((_,i)=>chosen.includes(i)?1:0):null
  }
  if(kind==='magicSquare'){
    const target=n*(n*n+1)/2, all=range(n*n).map(x=>x+1)
    lines.push(range(n).map(i=>i*n+i),range(n).map(i=>i*n+n-i-1))
    return searchBoard(start,all,g=>unique(g)&&lines.every(line=>{const v=line.map(i=>g[i]).filter(x=>x!=null);return v.length===n?sum(v)===target:sum(v)<target}))
  }
  if(kind==='knightsTour'){
    const pos=Array(n*n+1).fill(null);start.forEach((v,i)=>{if(v!=null)pos[v]=i})
    const occupied=new Set(pos.filter(x=>x!=null)),path=[]
    function walk(step){
      if(step>n*n)return true
      const options=pos[step]!=null?[pos[step]]:range(n*n).filter(i=>!occupied.has(i)&&!path.includes(i))
      for(const i of options){
        if(path.length&&!knight(path.at(-1),i,n))continue
        if(pos[step+1]!=null&&!knight(i,pos[step+1],n))continue
        path.push(i);if(walk(step+1))return true;path.pop()
      }
      return false
    }
    return walk(1)?cells.map((_,i)=>path.indexOf(i)+1):null
  }
  if(kind==='mapColouring'){
    const regions=[...new Set(cells.map(c=>c.region))],grid=regions.map(r=>cells.find(c=>c.region===r&&c.given)?.value??null)
    const edges=new Set()
    cells.forEach((c,i)=>neighbours(i,n).forEach(j=>{if(c.region!==cells[j].region)edges.add([Math.min(c.region,cells[j].region),Math.max(c.region,cells[j].region)].join(','))}))
    const answer=searchBoard(grid,[1,2,3,4],g=>[...edges].every(e=>{const [a,b]=e.split(',').map(Number).map(x=>regions.indexOf(x));return g[a]==null||g[b]==null||g[a]!==g[b]}))
    return answer?cells.map(c=>answer[regions.indexOf(c.region)]):null
  }
  const square=['sudoku','sumCages'].includes(kind)
  if(square){const s=Math.sqrt(n);for(const r of range(s))for(const c of range(s))lines.push(range(s*s).map(i=>(r*s+Math.floor(i/s))*n+c*s+i%s))}
  if(kind==='jigsawSudoku')lines.push(...groupsByBorder(cells,n))
  const cages=['sumCages','cageMath'].includes(kind)?groupsByBorder(cells,n).map(g=>({g,clue:cells[g.find(i=>cells[i].cage)]?.cage})):[] 
  function valid(g){
    if(!lines.every(line=>unique(line.map(i=>g[i]))))return false
    if(kind==='futoshiki'||kind==='kropki'){
      for(const [i,cell] of cells.entries())for(const [j,relation,sign] of [[i%n<n-1?i+1:null,cell.right,cell.rightSign],[i<n*(n-1)?i+n:null,cell.down,cell.downSign]]){
        if(j==null||g[i]==null||g[j]==null)continue
        const a=g[i],b=g[j]
        if(kind==='futoshiki'&&sign){const less=sign==='<'||sign==='⌃';if(less?a>=b:a<=b)return false}
        if(kind==='kropki'){const dot=Math.abs(a-b)===1?'white':a===2*b||b===2*a?'black':'';if(relation.includes('white')?dot!=='white':relation.includes('black')?dot!=='black':dot!=='')return false}
      }
    }
    for(const cage of cages){
      if(!cage.clue)return false
      const [_,count,op]=cage.clue.match(/^(\d+)(.*)$/),target=+count,v=cage.g.map(i=>g[i]).filter(x=>x!=null),complete=v.length===cage.g.length
      if(kind==='sumCages'&&!unique(v))return false
      if(!op||op==='+'){if(complete?sum(v)!==target:sum(v)>=target)return false}
      else if(op==='×'){const product=v.reduce((a,b)=>a*b,1);if(complete?product!==target:target%product!==0)return false}
      else if(complete&&op==='−'&&Math.abs(v[0]-v[1])!==target)return false
      else if(complete&&op==='÷'&&Math.max(...v)/Math.min(...v)!==target)return false
    }
    if(kind==='skyscrapers')for(const [kind,groups] of [['Row',rows],['Column',cols]]){
      const vis=a=>{let highest=0,count=0;for(const v of a)if(v>highest){highest=v;count++}return count}
      for(let i=0;i<n;i++){const line=groups[i].map(j=>g[j]);if(line.includes(null))continue
        const a=clue(kind+' '+(i+1))[0],b=clue((kind==='Row'?'Right row':'Bottom column')+' '+(i+1))[0]
        if(a&&vis(line)!==a||b&&vis([...line].reverse())!==b)return false}
    }
    return true
  }
  return searchBoard(start,nums,valid)
}
function solveLoneNumbers(d){
  const {cells,n}=d,values=cells.map(c=>Number(c.shown)),shade=new Set(),seen=new Set()
  function connected(){
    const free=range(values.length).filter(i=>!shade.has(i)),visited=new Set(free.slice(0,1)),queue=free.slice(0,1)
    for(let k=0;k<queue.length;k++)for(const j of neighbours(queue[k],n))if(!shade.has(j)&&!visited.has(j)){visited.add(j);queue.push(j)}
    return visited.size===free.length
  }
  function walk(){
    const key=[...shade].sort((a,b)=>a-b).join(',');if(seen.has(key))return false;seen.add(key)
    let pair=null
    outer:for(let i=0;i<values.length;i++)if(!shade.has(i))for(let j=i+1;j<values.length;j++){
      if(!shade.has(j)&&values[i]===values[j]&&(Math.floor(i/n)===Math.floor(j/n)||i%n===j%n)){pair=[i,j];break outer}
    }
    if(!pair)return connected()
    for(const i of pair)if(neighbours(i,n).every(j=>!shade.has(j))){shade.add(i);if(connected()&&walk())return true;shade.delete(i)}
    return false
  }
  return walk()?cells.map((_,i)=>shade.has(i)?1:0):null
}
function solveLightUp(d){
  const {cells,n}=d,white=range(n*n).filter(i=>!cells[i].wall),
    walls=range(n*n).filter(i=>cells[i].wall&&/^\d+$/.test(cells[i].shown))
  const light=new Map(white.map(i=>{const seen=[i]
    for(const [dr,dc] of [[0,1],[1,0],[0,-1],[-1,0]]){
      let r=Math.floor(i/n)+dr,c=i%n+dc
      while(r>=0&&r<n&&c>=0&&c<n&&!cells[r*n+c].wall){seen.push(r*n+c);r+=dr;c+=dc}
    }return [i,seen]}))
  const bulbs=new Set(),visited=new Set()
  function canPlace(i){return !bulbs.has(i)&&light.get(i).every(j=>!bulbs.has(j))&&walls.every(w=>!neighbours(w,n).includes(i)||neighbours(w,n).filter(j=>bulbs.has(j)).length<Number(cells[w].shown))}
  function walk(){
    const key=[...bulbs].sort((a,b)=>a-b).join(',');if(visited.has(key))return false;visited.add(key)
    for(const w of walls){const adj=neighbours(w,n).filter(j=>!cells[j].wall),used=adj.filter(j=>bulbs.has(j)).length,possible=adj.filter(canPlace).length
      if(used>Number(cells[w].shown)||used+possible<Number(cells[w].shown))return false}
    const lit=new Set([...bulbs].flatMap(i=>light.get(i))),unlit=white.filter(i=>!lit.has(i))
    if(!unlit.length)return walls.every(w=>neighbours(w,n).filter(j=>bulbs.has(j)).length===Number(cells[w].shown))
    const choices=unlit.map(i=>light.get(i).filter(canPlace)).sort((a,b)=>a.length-b.length)[0]
    for(const i of choices){bulbs.add(i);if(walk())return true;bulbs.delete(i)}
    return false
  }
  return walk()?cells.map((_,i)=>bulbs.has(i)?1:0):null
}
async function solveShapeFit(page,d){
  const {n,cells}=d
  const pieces=await page.getByRole('button',{name:/^Piece \d+$/}).evaluateAll(bs=>bs.map(b=>[...b.querySelectorAll('.tile')].map(t=>[Number(t.style.gridRow)-1,Number(t.style.gridColumn)-1])))
  const normal=coords=>{const r=Math.min(...coords.map(p=>p[0])),c=Math.min(...coords.map(p=>p[1]));return coords.map(([x,y])=>[x-r,y-c]).sort((a,b)=>a[0]-b[0]||a[1]-b[1])}
  const orientations=pieces.map(piece=>{const out=new Map();for(let flip=0;flip<2;flip++){let p=piece.map(([r,c])=>[r,flip?-c:c]);for(let k=0;k<4;k++){const q=normal(p);out.set(JSON.stringify(q),q);p=p.map(([r,c])=>[c,-r])}}return [...out.values()]})
  const solution=cells.map(c=>c?null:0),used=new Set()
  function walk(){
    const first=solution.indexOf(null)
    if(first<0)return used.size===pieces.length
    for(let k=0;k<pieces.length;k++)if(!used.has(k))for(const shape of orientations[k])for(const [ar,ac] of shape){
      const r=Math.floor(first/n)-ar,c=first%n-ac,placed=shape.map(([x,y])=>[r+x,c+y])
      if(placed.some(([x,y])=>x<0||x>=n||y<0||y>=n||solution[x*n+y]!==null))continue
      used.add(k);placed.forEach(([x,y])=>solution[x*n+y]=k+1)
      if(walk())return true
      placed.forEach(([x,y])=>solution[x*n+y]=null);used.delete(k)
    }
    return false
  }
  return walk()?solution:null
}
async function visibleMoves(d){
  const {kind,n,cells,rendered}=d
  if(kind==='towerOfHanoi'){
    const pegs=rendered.map(c=>({target:c.target,discs:(c.label.match(/discs (.*?)(, target)?$/)?.[1]??'').split(', ').map(Number).filter(Number.isFinite)}))
    const count=pegs.reduce((a,b)=>a+b.discs.length,0),start=range(count).map(i=>pegs.findIndex(p=>p.discs.includes(i+1))),target=pegs.findIndex(p=>p.target)
    return breadthFirst(start,v=>v.every(x=>x===target),v=>{
      const out=[];for(let from=0;from<3;from++){const disc=v.indexOf(from);if(disc<0)continue
        for(let to=0;to<3;to++)if(from!==to&&(v.indexOf(to)<0||v.indexOf(to)>disc)){const next=[...v];next[disc]=to;out.push([next,[from,to]])}}
      return out
    })
  }
  if(kind==='waterJugs'){
    const fields=rendered.map(s=>s.label.match(/^Jug (\d+), (\d+) of (\d+), target (\d+)$/).slice(1).map(Number))
    const start=fields.map(v=>v[1]),capacity=fields.map(v=>v[2]),target=fields.map(v=>v[3])
    return breadthFirst(start,v=>v.every((x,i)=>x===target[i]),water=>{
      const out=[];for(let from=0;from<3;from++)for(let to=0;to<3;to++){if(from===to)continue;const amount=Math.min(water[from],capacity[to]-water[to]);if(!amount)continue
        const next=[...water];next[from]-=amount;next[to]+=amount;out.push([next,[from,to]])}return out
    })
  }
  if(kind==='pegSolitaire'){
    const start=cells.map(c=>c?.value??0),target=cells.findIndex(c=>c?.target)
    return breadthFirst(start,v=>sum(v)===1&&v[target]===1,v=>{
      const out=[];for(let i=0;i<v.length;i++)if(v[i]===1)for(const [dr,dc] of [[0,2],[2,0],[0,-2],[-2,0]]){
        const r=Math.floor(i/n)+dr,c=i%n+dc;if(r<0||r>=n||c<0||c>=n)continue;const to=r*n+c,mid=(to+i)/2
        if(cells[to]&&cells[mid]&&v[to]===0&&v[mid]===1){const next=[...v];next[i]=next[mid]=0;next[to]=1;out.push([next,[i,to]])}
      }return out
    })
  }
  const k=n-1,storehouse=kind==='storehouseSowing'
  const path=storehouse?[2*n-1,...range(k).reverse(),...range(k).map(i=>n+i)]:[...range(n),...range(k).map(i=>(i+1)*n+k),...range(k).reverse().map(i=>k*n+i),...range(k-1).reverse().map(i=>(i+1)*n)]
  const start=path.map(i=>cells[i].value??0),total=sum(start)
  const own=i=>!storehouse?i>0:i>k
  return breadthFirst(start,v=>v[0]===total,v=>{
    const out=[];for(let i=1;i<v.length;i++)if(own(i)&&v[i]>0){
      const next=[...v];let pit=i
      for(;;){let hand=next[pit];next[pit]=0;let at=pit
        while(hand--){at=(at+1)%next.length;next[at]++}
        if(at===0)break
        if(next[at]>1){pit=at;continue}
        if(storehouse&&own(at)){const across=k-(at-k-1);next[0]+=next[at]+next[across];next[at]=next[across]=0}
        break
      }
      out.push([next,[path[i],path[i]]])
    }return out
  })
}

async function solveFromVisibleBoard(page){
  const d=await visibleGrid(page),{board,kind,n,cells}=d
  const cell=i=>board.getByRole('button',{name:new RegExp('^Row '+(Math.floor(i/n)+1)+', column '+(i%n+1)+',')})
  const moves=['towerOfHanoi','waterJugs','pegSolitaire','sowing','storehouseSowing']
  if(moves.includes(kind)){
    const solution=await visibleMoves(d); if(!solution)throw Error('No visible move solution: '+kind)
    for(const [from,to] of solution){
      const group=kind==='towerOfHanoi'?board.getByRole('button',{name:/^Peg /}):kind==='waterJugs'?board.getByRole('button',{name:/^Jug /}):null
      await (group?group.nth(from):cell(from)).click()
      if(from!==to)await (group?group.nth(to):cell(to)).click()
    }
    return
  }
  const solved=kind==='shapeFit'?await solveShapeFit(page,d):kind==='lightUp'?solveLightUp(d):kind==='loneNumbers'?solveLoneNumbers(d):visibleSolution(d)
  if(!solved)throw Error('No solution from visible clues: '+kind)
  if(kind==='mapColouring'){
    const done=new Set()
    for(let i=0;i<cells.length;i++)if(!done.has(cells[i].region)){const region=cells[i].region;done.add(region)
      if(cells.some(c=>c.region===region&&c.given))continue
      await page.getByRole('button',{name:'Colour '+solved[i],exact:true}).click();await cell(i).click()
    }
    return
  }
  if(kind==='shapeFit'){
    for(const piece of [...new Set(solved)].filter(x=>x>0)){await page.getByRole('button',{name:'Piece '+piece,exact:true}).click()
      for(let i=0;i<solved.length;i++)if(solved[i]===piece)await cell(i).click()
    }return
  }
  if(kind==='maze'){
    const path=mazeRoute(cells,n)
    expect(path.length).toBeGreaterThan(1)
    await mazeSwipe(page,board,path)
    return
  }
  if(['nonogram','queens','lightUp','loneNumbers'].includes(kind)){
    for(let i=0;i<cells.length;i++)if(cells[i]&&!cells[i].given&&solved[i]===1)await cell(i).click()
    return
  }
  for(let i=0;i<cells.length;i++)if(cells[i]&&!cells[i].given){
    await cell(i).click()
    if(kind==='takuzu'){if(solved[i]===0)await cell(i).click()}
    else await page.getByRole('button',{name:'Enter '+solved[i],exact:true}).click()
  }
}

for(const family of families.filter(k=>!['sudoku','waterJugs'].includes(k)))test('visible full completion: '+family,async({page},testInfo)=>{
  test.setTimeout(90000)
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page,family)
  await page.getByRole('button',{name:'Got it'}).click()
  await expect(page.locator('#board')).toHaveAttribute('data-kind',family)
  await solveFromVisibleBoard(page)
  await expect(page.locator('#status')).toHaveText('Puzzle solved!')
  await expect(page.locator('#record')).toContainText('Solved 1')
  await page.screenshot({path:testInfo.outputPath(family+'-solved.png'),fullPage:true})
  await page.getByRole('button',{name:'Back to puzzles'}).click()
  await assertQuickSolar(page,family,true)
  await page.reload()
  await readyAtlas(page)
  await assertQuickSolar(page,family,true)
})
test('real five-puzzle Daily clear earns a Star, unlocks Solar, then rolls to the next day with archive and sky preserved',async({page},testInfo)=>{
  test.setTimeout(180000)
  await page.clock.install({time:new Date('2026-12-28T12:00:00Z')})
  await page.goto('/')
  await readyAtlas(page)
  await page.getByRole('button',{name:'Today',exact:true}).click()
  const cards=page.locator('#dailyCards').getByRole('button')
  await expect(cards).toHaveCount(5)
  for(let i=0;i<5;i++){
    await cards.nth(i).click()
    const got=page.getByRole('button',{name:'Got it'})
    if(await got.isVisible())await got.click()
    // Sudoku is solved from visible givens, not a prewritten solution.
    if(await page.locator('#board').getAttribute('data-kind')==='sudoku')await solveVisibleSudoku(page)
    else await solveFromVisibleBoard(page)
    await expect(page.locator('#status')).toHaveText('Puzzle solved!')
  }
  await expect(page.getByLabel('Photon Core')).toHaveText('5/10')
  await expect(page.locator('#dailyRewards')).toContainText('Stardust 5')
  await expect(page.locator('#dailyRewards')).toContainText('Stars 1')
  await expect(page.getByRole('button',{name:'Solar difficulty'})).not.toHaveAttribute('aria-description','Locked, preview only')
  await page.getByRole('button',{name:'Back to puzzles'}).click()
  await page.getByRole('button',{name:'Day streak',exact:true}).click()
  const dialog=page.getByRole('dialog',{name:'Day streak',exact:true})
  await expect(dialog.getByRole('button',{name:'1 Star',exact:true})).toBeVisible()
  await dialog.getByRole('button',{name:'1 Star',exact:true}).click()
  await expect(page.getByRole('button',{name:'Star · 2026-12-28',exact:true})).toBeVisible()
  await page.screenshot({path:testInfo.outputPath('earned-star-sky.png'),fullPage:true})
  await page.getByRole('button',{name:'Close day streak',exact:true}).click()
  await page.clock.fastForward(24*60*60*1000)
  await page.getByRole('button',{name:'Today',exact:true}).click()
  await assertDailyDate(page,'2026-12-29')
  await expect(page.locator('#dailyRewards')).toContainText('Stardust 0')
  await expect(page.locator('#dailyRewards')).toContainText('Stars 1')
  await expect(page.getByLabel('Photon Core')).toHaveText('10/10')
  await page.getByRole('button',{name:'Profile',exact:true}).click()
  await page.getByRole('button',{name:'Archive',exact:false}).click()
  await page.getByRole('dialog',{name:'Archive',exact:true}).getByLabel('Daily day',{exact:true}).selectOption('2026-12-28')
  await page.getByRole('button',{name:'View day',exact:true}).click()
  await expect(page.locator('#dailyRewards')).toContainText('Stardust 5')
  await expect(page.getByRole('button',{name:'Solar difficulty'})).not.toHaveAttribute('aria-description','Locked, preview only')
})

test('solo restart is a visible, deliberate paid retry; cancel preserves the board and practice disallows restart',async({page})=>{
  await page.goto('/?seed=42')
  await readyAtlas(page)
  await startFree(page)
  await page.getByRole('button',{name:'Got it'}).click()
  const board=page.getByRole('group',{name:'Sudoku board'})
  const first=board.getByRole('button',{name:/^Row \d+, column \d+, empty$/}).first()
  const label=await first.getAttribute('aria-label')
  await first.click()
  await page.getByRole('button',{name:'Enter 1',exact:true}).click()
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
  await page.getByRole('button',{name:'Photons',exact:true}).click()
  await expect(page.getByRole('dialog',{name:'Photons'})).toBeVisible()
  await expect(page.getByLabel('Next Photon')).toBeVisible()
  await page.getByRole('button',{name:'Close Photons',exact:true}).click()
  await page.getByRole('button',{name:'Resume',exact:true}).click()
  await page.getByRole('button',{name:'Restart puzzle',exact:true}).click()
  await page.getByRole('button',{name:'Cancel',exact:true}).click()
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
  await page.getByRole('button',{name:'Resume',exact:true}).click()
  await expect(page.getByRole('button',{name:/^Undo/})).toBeEnabled()
  await page.getByRole('button',{name:'Restart puzzle',exact:true}).click()
  await page.getByRole('button',{name:'Restart · 1 Photon',exact:true}).click()
  await expect(page.getByLabel('Photon Core')).toHaveText('8/10')
  await expect(board.getByRole('button',{name:label,exact:true})).toBeEnabled()
  await expect(page.getByRole('button',{name:'Undo',exact:true})).toBeDisabled()
  await expect(page.getByLabel('Time')).toHaveText('0:00')
})


// Solve from the rendered tile labels, not the engine's hidden solution or state.
test('internal Sliding Tiles is a real visible solo puzzle',async({page})=>{
  await page.goto('/?seed=42')
  await readyAtlas(page)
  const catalogue=await openCatalogue(page)
  const tiles=catalogue.getByRole('button',{name:'Sliding Tiles planet',exact:true})
  if(process.env.LOGIVERSE_INTERNAL_PUZZLES!=='true'){
    await expect(tiles).toHaveCount(0)
    return
  }
  await tiles.click()
  await page.locator('#quickGameDialog').getByRole('button',{name:'Lunar',exact:true}).click()
  await page.getByRole('button',{name:'Got it'}).click()
  const board=page.locator('#board')
  const read=async()=> (await board.getByRole('button').evaluateAll(nodes=>nodes.map(n=>n.getAttribute('aria-label')))).map(s=>s.startsWith('Blank')?0:Number(s.match(/^Tile (\d+)/)[1]))
  const original=await read(),goal='123456780'
  expect([...original].sort()).toEqual([0,1,2,3,4,5,6,7,8])
  const next=(v)=>{const blank=v.indexOf(0);return v.flatMap((_,i)=>Math.abs(Math.floor(i/3)-Math.floor(blank/3))+Math.abs(i%3-blank%3)===1?[i]:[])}
  const solve=(initial)=>{
    const queue=[[initial,[]]],seen=new Set([initial.join('')]);let at=0
    while(at<queue.length){let [v,path]=queue[at++];if(v.join('')===goal)return path
      for(const i of next(v)){let u=[...v],b=u.indexOf(0);[u[i],u[b]]=[u[b],u[i]];const key=u.join('');if(!seen.has(key)){seen.add(key);queue.push([u,[...path,v[i]]])}}}
    throw Error('Unsolvable rendered board')
  }
  const route=solve(original);expect(route.length).toBeGreaterThanOrEqual(4);expect(route.length).toBeLessThanOrEqual(6)
  const tap=tile=>board.getByRole('button',{name:new RegExp(`^Tile ${tile},`)}).click()
  await tap(route[0]);expect(await read()).not.toEqual(original)
  await page.getByRole('button',{name:/^Undo/}).click();expect(await read()).toEqual(original)
  for(const tile of route)await tap(tile)
  await expect(page.locator('#status')).toHaveText('Puzzle solved!')
  await expect(page.getByLabel('Photon Core')).toContainText('9/10')
  await page.reload();await expect(page.locator('#status')).toHaveText('Puzzle solved!',{timeout:30000})
})

test('native-style navigation, Daily orbit, Atlas planets and compact wallet use visible controls',async({page},testInfo)=>{
  await page.setViewportSize({width:430,height:932})
  await page.clock.install({time:new Date('2027-02-08T12:00:00Z')})
  await page.goto('/?seed=42')
  await readyAtlas(page)
  const nav=page.getByRole('navigation',{name:'Modes'})
  await expect(nav.getByRole('button')).toHaveCount(5)
  const rect=await nav.boundingBox()
  expect(rect.y+rect.height).toBeCloseTo(932,0)
  await expect(page.getByRole('button',{name:'Sudoku planet',exact:true})).toBeVisible()
  await expect(page.getByRole('heading',{name:/^East Asia \d+\/\d+$/})).toBeVisible()
  await page.screenshot({path:testInfo.outputPath('native-parity-atlas.png')})
  const catalog=await openCatalogue(page)
  await page.screenshot({path:testInfo.outputPath('native-parity-free-play.png')})
  await catalog.getByRole('button',{name:'Sudoku planet',exact:true}).click()
  await page.screenshot({path:testInfo.outputPath('native-parity-quick-game.png')})
  await page.getByRole('button',{name:'Close puzzle details',exact:true}).click()
  await nav.getByRole('button',{name:'Today',exact:true}).click()
  await expect(page.getByRole('heading',{name:'Daily Challenge'})).toBeVisible()
  await expect(page.getByRole('button',{name:'Lunar difficulty'})).toHaveAttribute('aria-pressed','true')
  const solar=page.getByRole('button',{name:'Solar difficulty'})
  await expect(solar).toHaveAttribute('aria-description','Locked, preview only')
  await solar.click()
  await expect(solar).toHaveAttribute('aria-pressed','true')
  await expect(page.locator('#dailyCards').getByRole('button')).toHaveCount(0)
  await expect(page.getByText('Clear Lunar to unlock Solar.',{exact:true})).toBeVisible()
  await expect(page.getByLabel('Photon Core')).toHaveText('10/10')
  await expect(page.getByRole('button',{name:'Photons',exact:true})).toHaveAccessibleDescription('Core 10 of 10; full')
  const normalPill=page.locator('#notchPill')
  await expect(normalPill).toHaveCSS('background-color','rgba(0, 0, 0, 0)')
  await expect(normalPill.locator('.notch-refill-track')).toBeHidden()
  const normalFrame=await normalPill.boundingBox()
  await page.getByRole('button',{name:'Lunar difficulty'}).click()
  const orbit=page.locator('#dailyCards').getByRole('button')
  await expect(orbit).toHaveCount(5)
  const positions=await orbit.evaluateAll(nodes=>nodes.map(n=>({x:n.getBoundingClientRect().x,y:n.getBoundingClientRect().y})))
  expect(new Set(positions.map(p=>p.x)).size).toBeGreaterThan(3)
  await page.screenshot({path:testInfo.outputPath('native-parity-today.png')})
  await nav.getByRole('button',{name:'Inception',exact:true}).click()
  await expect(page.locator('#starMap .planet').first()).toBeVisible()
  await page.screenshot({path:testInfo.outputPath('native-parity-journey.png')})
  await nav.getByRole('button',{name:'League practice',exact:true}).click()
  await expect(page.locator('#leagueTiles').getByRole('button')).toHaveCount(3)
  await expect(page.getByRole('button',{name:'Asteroid',exact:true})).toHaveAttribute('aria-pressed','true')
  await expect(page.getByRole('button',{name:'Previous practice tier'})).toBeDisabled()
  await page.getByRole('button',{name:'Comet',exact:true}).click()
  await expect(page.getByRole('button',{name:'Comet',exact:true})).toHaveAttribute('aria-pressed','true')
  await page.getByRole('combobox',{name:'Practice league'}).selectOption({label:'Singularity'})
  await expect(page.getByRole('button',{name:'Next practice tier'})).toBeDisabled()
  await expect(page.locator('#leagueTiles').getByRole('button')).toHaveCount(3)
  await expect(page.getByRole('button',{name:'Pulsar',exact:true})).toBeVisible()
  await expect(page.locator('#practiceScore svg[data-league-id="8"]')).toBeVisible()
  await expect(page.locator('#practiceScore strong')).toBeVisible()
  await expect(page.getByRole('button',{name:'Asteroid',exact:true})).toHaveCount(0)
  await expect(page.locator('#practiceCards').getByRole('button')).toHaveCount(5)
  await page.screenshot({path:testInfo.outputPath('native-parity-league.png')})
  await nav.getByRole('button',{name:'Profile',exact:true}).click()
  await expect(page.getByRole('heading',{name:'Profile',exact:true})).toBeVisible()
  await page.screenshot({path:testInfo.outputPath('native-parity-profile.png')})
  await nav.getByRole('button',{name:'Atlas',exact:true}).click()
  await page.getByRole('button',{name:'Sudoku planet',exact:true}).click()
  await page.locator('#quickGameDialog').getByRole('button',{name:'Lunar',exact:true}).click()
  await page.getByRole('button',{name:'Got it',exact:true}).click()
  await expect(nav).toBeHidden()
  await page.getByRole('button',{name:/^Row \d+, column \d+, empty$/}).first().click()
  await page.getByRole('button',{name:'Enter 1',exact:true}).click()
  await expect(page.getByRole('button',{name:'Pause',exact:true})).toBeEnabled()
  await expect(page.getByRole('button',{name:'Photons',exact:true})).toBeVisible()
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
  const notch=page.getByRole('button',{name:'Photons',exact:true})
  await expect(notch).toHaveAccessibleDescription(/Core 9 of 10; next Photon in \d+ minutes?/i)
  const capsule=notch.locator('#notchPill'),track=capsule.locator('.notch-refill-track'),fill=track.locator('.notch-refill-fill')
  await expect(capsule).toHaveAttribute('data-refilling','true')
  await expect(capsule).not.toHaveCSS('background-color','rgba(0, 0, 0, 0)')
  await expect(track).toBeVisible()
  const clockPill=page.locator('#clockRow')
  const glass=await capsule.evaluate(e=>({fill:getComputedStyle(e).backgroundColor,edge:getComputedStyle(e).boxShadow}))
  expect(await clockPill.evaluate(e=>({fill:getComputedStyle(e).backgroundColor,edge:getComputedStyle(e).boxShadow}))).toEqual(glass)
  const clockFrame=await clockPill.boundingBox(),photonFrame=await capsule.boundingBox()
  expect(clockFrame.width).toBeCloseTo(photonFrame.width,0)
  expect(clockFrame.height).toBeCloseTo(photonFrame.height,0)
  expect(clockFrame.y).toBeCloseTo(photonFrame.y,0)
  expect((await page.getByRole('button',{name:'Pause',exact:true}).boundingBox()).height).toBeGreaterThanOrEqual(44)
  const tip=await track.evaluate(e=>{const s=getComputedStyle(e,'::after');return {animation:s.animationName,content:s.content,position:parseFloat(s.left)}})
  expect(tip.animation).toBe('photonTipPulse')
  expect(tip.content).not.toBe('none')
  await page.emulateMedia({reducedMotion:'reduce'})
  expect(await track.evaluate(e=>getComputedStyle(e,'::after').animationName)).toBe('none')
  await page.emulateMedia({reducedMotion:'no-preference'})
  const trackWidth=(await track.boundingBox()).width
  const beforeFill=await fill.evaluate(e=>parseFloat(getComputedStyle(e).width))
  await page.clock.fastForward(15*60*1000)
  const afterFill=await fill.evaluate(e=>parseFloat(getComputedStyle(e).width))
  expect((afterFill-beforeFill)/trackWidth).toBeGreaterThan(.24)
  const movedTip=await track.evaluate(e=>parseFloat(getComputedStyle(e,'::after').left))
  expect(movedTip-tip.position).toBeGreaterThan(trackWidth*.2)
  const sun=await capsule.locator('#notchCharge').boundingBox(),digits=await capsule.locator('#core').boundingBox(),pill=await capsule.boundingBox(),hit=await notch.boundingBox()
  expect(Math.abs((sun.y+sun.height/2)-(digits.y+digits.height/2))).toBeLessThan(2)
  expect(sun.width).toBeCloseTo(sun.height,0)
  expect(sun.height).toBeGreaterThanOrEqual(digits.height*1.1)
  expect(hit.height).toBeGreaterThanOrEqual(44)
  expect(pill.height).toBeLessThan(hit.height)
  expect(pill.width).toBeCloseTo(normalFrame.width,0)
  expect(pill.height).toBeCloseTo(normalFrame.height,0)
  expect(pill.x).toBeCloseTo(normalFrame.x,0)
  expect(pill.y).toBeCloseTo(normalFrame.y,0)
  await expect(notch).not.toContainText('Next Photon')
  const portraitBoard=await page.locator('#board').boundingBox(),top=await page.locator('#gameTopControls').boundingBox()
  expect(portraitBoard.y-(top.y+top.height)).toBeLessThan(24)
  await page.screenshot({path:testInfo.outputPath('native-parity-board.png')})
  await page.getByRole('button',{name:'Photons',exact:true}).click()
  const wallet=page.getByRole('dialog',{name:'Photons',exact:true})
  await expect(wallet).toBeVisible()
  await expect(wallet.getByLabel('Next Photon')).toBeVisible()
  await expect(wallet.getByRole('button',{name:'Refill Core from Vault'})).toHaveCount(0)
  const a=await wallet.locator('#walletBalance').boundingBox(),b=await wallet.getByLabel('Next Photon').boundingBox()
  expect(a.x+a.width).toBeLessThan(b.x)
  await page.screenshot({path:testInfo.outputPath('native-parity-wallet.png')})
  await wallet.getByRole('button',{name:'Close Photons'}).click()
  await expect(page.getByRole('button',{name:'Resume',exact:true})).toBeEnabled()
  await expect(capsule).not.toHaveCSS('background-color','rgba(0, 0, 0, 0)')
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
  await page.getByRole('button',{name:'Resume',exact:true}).click()
  await expect(page.getByRole('button',{name:'Undo',exact:true})).toBeEnabled()
  expect(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true)
  await page.getByRole('button',{name:'Back to puzzles',exact:true}).click()
  await expect(nav).toBeVisible()
  await expect(capsule).toHaveCSS('background-color','rgba(0, 0, 0, 0)')
  await expect(track).toBeVisible()
  await expect(page.getByLabel('Photon Core')).toHaveText('9/10')
  const returned=await capsule.boundingBox()
  expect(returned.x).toBeCloseTo(pill.x,0)
  expect(returned.y).toBeCloseTo(pill.y,0)
  expect(returned.width).toBeCloseTo(pill.width,0)
  expect(returned.height).toBeCloseTo(pill.height,0)
  await page.screenshot({path:testInfo.outputPath('native-parity-normal-refill.png')})
})
