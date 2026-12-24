/* eslint-disable react-hooks/refs -- Gesture refs are read only in pointer handlers and effects. */
import { useEffect, useRef, useState } from 'react'

const key='aquaculture-mobile-navigation-v1'
const defaults=['dashboard','feeding','ponds','stocking']
export default function MobileFarmNav({modules,active,onSelect,onSignOut}){
 const [saved,setSaved]=useState(()=>{try{const v=JSON.parse(localStorage.getItem(key));return Array.isArray(v)?v:defaults}catch{return defaults}})
 const [more,setMore]=useState(false),[editing,setEditing]=useState(false),[drag,setDrag]=useState(null),[selected,setSelected]=useState(null)
 const timer=useRef(null),gesture=useRef(null),suppress=useRef(false),nav=useRef(null)
 const ids=modules.map(m=>m.id)
 const primary=[...new Set([...saved,...defaults,...ids])].filter(id=>ids.includes(id)).slice(0,4)
 const secondary=modules.filter(m=>!primary.includes(m.id))
 useEffect(()=>{localStorage.setItem(key,JSON.stringify(saved))},[saved])
 useEffect(()=>()=>clearTimeout(timer.current),[])
 useEffect(()=>{
  if(!more)return
  const outside=e=>{if(!nav.current?.contains(e.target)){setMore(false);setEditing(false);setSelected(null)}}
  document.addEventListener('pointerdown',outside)
  return()=>document.removeEventListener('pointerdown',outside)
 },[more])
 function swap(from,to){
  if(!from||!to||from===to||!ids.includes(from)||!ids.includes(to))return
  const next=[...primary],a=next.indexOf(from),b=next.indexOf(to)
  if(a>=0&&b>=0)[next[a],next[b]]=[next[b],next[a]]
  else if(a>=0)next[a]=to
  else if(b>=0)next[b]=from
  setSaved(next);setSelected(null)
 }
 function down(e,id){
  if(e.button!==0)return
  suppress.current=false
  const el=e.currentTarget,pointerId=e.pointerId
  gesture.current={id,x:e.clientX,y:e.clientY,pointerId,active:false}
  clearTimeout(timer.current)
  timer.current=setTimeout(()=>{
   const g=gesture.current
   if(!g)return
   g.active=true;suppress.current=true
   el.setPointerCapture?.(pointerId)
   setEditing(true);setMore(true);setSelected(null)
   setDrag({id,x:g.x,y:g.y})
  },450)
 }
 function move(e){
  const g=gesture.current
  if(!g||g.pointerId!==e.pointerId)return
  if(!g.active){if(Math.hypot(e.clientX-g.x,e.clientY-g.y)>10)clearTimeout(timer.current);return}
  e.preventDefault();setDrag({id:g.id,x:e.clientX,y:e.clientY})
  const menu=nav.current?.querySelector('.farm-mobile-more-menu')
  if(menu){const rect=menu.getBoundingClientRect();if(e.clientX>=rect.left&&e.clientX<=rect.right){if(e.clientY<rect.top+35)menu.scrollTop-=12;else if(e.clientY>rect.bottom-35)menu.scrollTop+=12}}
 }
 function up(e){
  clearTimeout(timer.current)
  const g=gesture.current
  if(g?.active){
   const target=document.elementFromPoint(e.clientX,e.clientY)?.closest('[data-mobile-module]')?.dataset.mobileModule
   if(target)swap(g.id,target)
   suppress.current=true
  }
  gesture.current=null;setDrag(null)
 }
 function cancel(){clearTimeout(timer.current);gesture.current=null;setDrag(null)}
 function click(id){
  if(suppress.current){suppress.current=false;return}
  if(editing){if(selected&&selected!==id)swap(selected,id);else setSelected(id);return}
  onSelect(id);setMore(false)
 }
 return <nav ref={nav} className="farm-mobile-nav" aria-label="Mobile farm navigation">
 {primary.map(id=>{const item=modules.find(m=>m.id===id);return <button type="button" key={id} data-mobile-module={id} onPointerDown={e=>down(e,id)} onPointerMove={move} onPointerUp={up} onPointerCancel={cancel} onContextMenu={e=>e.preventDefault()} className={`farm-mobile-nav-item ${active===id?'active':''} ${selected===id?'nav-dragging':''}`} onClick={()=>click(id)}><i className={`bi ${item.icon}`}/><span>{item.label}</span></button>})}
 <div className="farm-mobile-more-wrap"><button type="button" className={`farm-mobile-nav-item ${more?'active':''}`} onClick={()=>{setMore(v=>!v);setEditing(false);setSelected(null)}} aria-expanded={more}><i className="bi bi-three-dots"/><span>More</span></button>
 {more&&<div className="farm-mobile-more-menu">
 <button type="button" onClick={()=>{setEditing(v=>!v);setSelected(null)}}><i className={`bi ${editing?'bi-check-lg':'bi-sliders'}`}/>{editing?'Done editing':'Customize navigation'}</button>
 {editing&&<p className="nav-edit-hint">Drag an icon onto another, or tap two modules to swap.</p>}
 {editing&&primary.map(id=>{const item=modules.find(m=>m.id===id);return <button key={id} type="button" data-mobile-module={id} onPointerDown={e=>down(e,id)} onPointerMove={move} onPointerUp={up} onPointerCancel={cancel} onContextMenu={e=>e.preventDefault()} className={`nav-edit-item ${selected===id?'nav-dragging':''}`} onClick={()=>click(id)}><i className={`bi ${item.icon}`}/>{item.label}<i className="bi bi-grip-vertical"/></button>})}
 {secondary.map(item=><button type="button" key={item.id} data-mobile-module={item.id} onPointerDown={e=>down(e,item.id)} onPointerMove={move} onPointerUp={up} onPointerCancel={cancel} onContextMenu={e=>e.preventDefault()} className={selected===item.id?'nav-dragging':active===item.id?'active':''} onClick={()=>click(item.id)}><i className={`bi ${item.icon}`}/>{item.label}{editing&&<i className="bi bi-grip-vertical"/>}</button>)}
 {!editing&&<button type="button" onClick={onSignOut}><i className="bi bi-box-arrow-right"/>Sign out</button>}
 </div>}</div>
 {drag&&<div className="farm-nav-drag-ghost" aria-hidden="true" style={{left:drag.x,top:drag.y}}><i className={`bi ${modules.find(m=>m.id===drag.id)?.icon||''}`}/></div>}
 </nav>
}
