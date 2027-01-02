const pageTurnKeys=new Set(['ArrowUp','ArrowDown','ArrowLeft','ArrowRight','PageUp','PageDown',' ']);

// Page-turn controls and paged reading keys persist only after the committed
// page turn. Generic reading-input persistence must not write the old page when
// a drag is still active, cancelled, or returns to its origin.
export function pageTurnOwnsProgressInput(event,paged=false){
  if(event?.target?.closest?.('[data-page-turn],.paper-turn-handle,[data-paper-turning],[data-paper-dragging]'))return true;
  return event?.type==='keydown'&&paged&&pageTurnKeys.has(event.key);
}
