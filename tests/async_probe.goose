// Experimental scheduler features stay in this program.
struct Done { ticket: i64, count: i32, status: i32 }
var totals: i32[>..] = [];
var marker: i32      = 1;

extern fn fill_batch(events: Done[:]) -> i64;

fn add(index: u32 in totals, n: i32) { totals[index] += n; }

coro fn wait_for(ticket: i64) -> i32 yield i64 resume Done {
    let event = yield ticket;
    assert(event.ticket == ticket && event.status == 0);
    event.count
}

thread_fn worker() {
    marker = 9;
    let event = qget<Done>();
    assert(event.ticket == 41 && event.count == 7);
}

fn main() {
    var events: Done[4] = [Done { 0, 0, 0 }; 4];
    assert(fill_batch(events[1..3]) == 2);
    assert(events[0].ticket == 0 && events[3].ticket == 0);
    var f = wait_for { 41 };
    let pending, more = resume(f, events[0]);
    assert(more && pending == 41);
    assert(events[1].ticket == 42 && events[1].status == 995);
    let ignored, again = resume(f, events[2]);
    assert(!again && result(f) == 7);
    totals.push(0);
    add(0 as u32 in totals, result(f));
    assert(totals[0] == 7);
    qlimit<Done>(1);
    assert(qput(events[2]) && !qput(events[1]));
    events[2].ticket = 0;
    let id = thread_spawn(worker);
    thread_wait(id);
    let empty, ok = qpoll<Done>();
    assert(!ok && marker == 1);
    print("async probe passed");
}
