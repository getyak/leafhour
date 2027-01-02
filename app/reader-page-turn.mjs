const clamp=value=>Math.max(0,Math.min(1,Number(value)||0));
export const withinPaperSnapshotBudget=(elements,characters)=>elements<=1200&&characters<=48000;

export const pageTurnThresholds=Object.freeze({
  minimumCommitDistance:16,
  reversalVelocity:180,
  flickVelocity:500,
  minimumCommitRatio:.28,
  minimumCommitPoints:40,
});

export function pageTurnCommitDistance(width){
  const safe=Number.isFinite(width)?Math.max(0,width):0;
  return Math.max(pageTurnThresholds.minimumCommitPoints,safe*pageTurnThresholds.minimumCommitRatio);
}

// Distance and velocity are signed toward the proposed direction (CSS px, px/s).
// Only an ended gesture may commit; a reversal at release cancels even after a
// long drag, matching the native readers.
export function shouldCommitPageTurn({distance,width,velocity,ended=true}={}){
  if(!ended||!Number.isFinite(distance)||!Number.isFinite(width)||!Number.isFinite(velocity))return false;
  if(distance<pageTurnThresholds.minimumCommitDistance||velocity<=-pageTurnThresholds.reversalVelocity)return false;
  return distance>=pageTurnCommitDistance(width)||velocity>pageTurnThresholds.flickVelocity;
}

// Visual leaf state only. The reader commits a page at the release decision;
// the spring either settles forward for a committed turn or returns to rest.
export function createPageTurn({requestFrame,cancelFrame,onPaint,reducedMotion=()=>false}){
  let progress=0,velocity=0,direction=1,target=0,frame=null,last=null,epoch=0,disposed=false,active=false;
  const snapshot=()=>({progress,direction,active});
  const stop=()=>{epoch++;if(frame!==null)cancelFrame(frame);frame=null;last=null;};
  const paint=()=>onPaint(snapshot());
  function finish(){
    active=false;progress=0;velocity=0;frame=null;last=null;epoch++;paint();
  }
  function settle(destination){
    stop();target=destination;active=true;
    if(reducedMotion()){
      active=false;progress=0;velocity=0;paint();return;
    }
    paint();
    const ticket=epoch;
    const tick=time=>{
      if(disposed||ticket!==epoch)return;
      const dt=last===null?1/60:Math.max(.001,Math.min(.04,(time-last)/1000));last=time;
      velocity+=((target-progress)*400-38*velocity)*dt;progress=clamp(progress+velocity*dt);paint();
      if(Math.abs(target-progress)<.001&&Math.abs(velocity)<.02){finish();return;}
      frame=requestFrame(tick);
    };
    frame=requestFrame(tick);
  }
  return {
    get active(){return active;},
    settle,
    grab(next){
      if(disposed)return null;
      stop();direction=next===-1?-1:1;active=true;progress=0;velocity=0;paint();return snapshot();
    },
    drag(value,speed=0){if(disposed||!active)return;progress=clamp(value);velocity=Number.isFinite(speed)?Math.max(-8,Math.min(8,speed)):0;paint();},
    cancel(){const visible=active||progress>0;stop();active=false;progress=0;velocity=0;if(visible)paint();},
    dispose(){if(disposed)return;this.cancel();disposed=true;}
  };
}

// Integrate a short strip chain along the leaf. Its length stays constant while
// the local tangent changes, so the paper bends instead of rotating as a board.
export function leafSegments(progress,width,count=5,direction=1){
  if(!Number.isFinite(width)||width<=0)return [];
  const p=clamp(progress),n=Math.max(1,Math.min(8,Math.floor(count)||1)),step=width/n;
  const base=direction===-1?Math.PI*(1+p):-Math.PI*p,bend=Math.sin(Math.PI*p)*1.1;
  let x=0,z=0;const segments=[];
  for(let i=0;i<n;i++){
    const radians=base+bend*((i+.5)/n-.5);
    segments.push({x,z,angle:radians*180/Math.PI,width:step});
    x+=Math.cos(radians)*step;z-=Math.sin(radians)*step;
  }
  return segments;
}

export function leafDragProgress(distance,width){
  if(!Number.isFinite(width)||width<=0)return 0;
  if(distance<=0)return 0;if(distance>=width*2)return 1;
  const edge=width-distance;let low=0,high=1;
  for(let i=0;i<14;i++){
    const middle=(low+high)/2,last=leafSegments(middle,width,4,1).at(-1);
    const x=last.x+Math.cos(last.angle*Math.PI/180)*last.width;
    if(x>edge)low=middle;else high=middle;
  }
  return (low+high)/2;
}
