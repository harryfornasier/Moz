#include <pulse/pulseaudio.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
static pa_threaded_mainloop *m; static int started, underflows, events, infos; static pa_volume_t got; static pa_sample_spec gotspec;
#define CHECK(x) do{ if(!(x)){printf("FAILED line %d: %s\n",__LINE__,#x);exit(1);} }while(0)
static void cs(pa_context*c,void*u){pa_threaded_mainloop_signal(m,0);} static void ss(pa_stream*s,void*u){pa_threaded_mainloop_signal(m,0);}
static void st(pa_stream*s,void*u){started++;} static void uf(pa_stream*s,void*u){underflows++;pa_threaded_mainloop_signal(m,0);}
static void ok(pa_stream*s,int r,void*u){*(int*)u=r;pa_threaded_mainloop_signal(m,0);} static void cok(pa_context*c,int r,void*u){*(int*)u=r;pa_threaded_mainloop_signal(m,0);}
static void ev(pa_context*c,pa_subscription_event_type_t t,uint32_t i,void*u){CHECK((t&PA_SUBSCRIPTION_EVENT_FACILITY_MASK)==PA_SUBSCRIPTION_EVENT_SINK_INPUT&&(t&PA_SUBSCRIPTION_EVENT_TYPE_MASK)==PA_SUBSCRIPTION_EVENT_CHANGE);events++;}
static void inf(pa_context*c,const pa_sink_input_info*i,int eol,void*u){if(!eol){got=pa_cvolume_avg(&i->volume);gotspec=i->sample_spec;CHECK(i->has_volume&&i->volume_writable&&!i->corked);infos++;}else pa_threaded_mainloop_signal(m,0);}
static void done(pa_operation*o){CHECK(o);while(pa_operation_get_state(o)==PA_OPERATION_RUNNING)pa_threaded_mainloop_wait(m);pa_operation_unref(o);}
int main(){int r=0;CHECK(m=pa_threaded_mainloop_new());pa_context*c=pa_context_new(pa_threaded_mainloop_get_api(m),"t");pa_context_set_state_callback(c,cs,0);
CHECK(!pa_context_connect(c,0,0,0));CHECK(!pa_threaded_mainloop_start(m));pa_threaded_mainloop_lock(m);
while(pa_context_get_state(c)!=PA_CONTEXT_READY){CHECK(PA_CONTEXT_IS_GOOD(pa_context_get_state(c)));pa_threaded_mainloop_wait(m);}
pa_context_set_subscribe_callback(c,ev,0);pa_operation*o=pa_context_subscribe(c,PA_SUBSCRIPTION_MASK_SINK_INPUT,cok,&r);done(o);CHECK(r==1);
pa_sample_spec sp={PA_SAMPLE_FLOAT32LE,44100,2};pa_stream*s=pa_stream_new_with_proplist(c,"x",&sp,0,0);CHECK(s);
pa_stream_set_state_callback(s,ss,0);pa_stream_set_started_callback(s,st,0);pa_stream_set_underflow_callback(s,uf,0);
size_t half=pa_usec_to_bytes(500000,&sp);pa_buffer_attr a={-1,half,half/2,-1,-1};
CHECK(!pa_stream_connect_playback(s,0,&a,PA_STREAM_START_CORKED,0,0));while(pa_stream_get_state(s)!=PA_STREAM_READY){CHECK(PA_STREAM_IS_GOOD(pa_stream_get_state(s)));pa_threaded_mainloop_wait(m);}
CHECK(pa_stream_is_corked(s)==1);CHECK(pa_stream_writable_size(s)==half);
r=0;done(pa_stream_cork(s,0,ok,&r));CHECK(r==1);
struct timeval t0,t1;pa_gettimeofday(&t0);long total=0;float buf[882];double ph=0;
while(total<2*44100*8){size_t w=pa_stream_writable_size(s);if(w>=sizeof buf){for(int i=0;i<441;i++){buf[2*i]=buf[2*i+1]=.5*sin(ph);ph+=.0626;}CHECK(!pa_stream_write(s,buf,sizeof buf,0,0,PA_SEEK_RELATIVE));total+=sizeof buf;}
else{pa_threaded_mainloop_unlock(m);usleep(5000);pa_threaded_mainloop_lock(m);}}
CHECK(started==1&&!underflows);r=0;done(pa_stream_update_timing_info(s,ok,&r));const pa_timing_info*t=pa_stream_get_timing_info(s);CHECK(t&&t->playing&&t->write_index==total&&t->read_index>0&&t->read_index<total&&t->sink_usec<200000);
printf("queued %ld bytes, sink %llu us\n",(long)(t->write_index-t->read_index),(unsigned long long)t->sink_usec);
pa_cvolume v;pa_cvolume_set(&v,2,PA_VOLUME_NORM/2);r=0;done(pa_context_set_sink_input_volume(c,pa_stream_get_index(s),&v,cok,&r));CHECK(r==1&&events==1);
done(pa_context_get_sink_input_info(c,pa_stream_get_index(s),inf,0));CHECK(infos==1&&got==PA_VOLUME_NORM/2&&gotspec.rate==44100&&gotspec.channels==2);
while(!underflows)pa_threaded_mainloop_wait(m);pa_gettimeofday(&t1);double el=pa_timeval_diff(&t1,&t0)/1e6;printf("played 2.0 s of sound in %.2f s\n",el);CHECK(el>1.8&&el<2.4);
CHECK(!pa_stream_write(s,buf,sizeof buf,0,0,0));r=0;done(pa_stream_flush(s,ok,&r));CHECK(r==1&&pa_stream_writable_size(s)==half);
r=0;done(pa_stream_cork(s,1,ok,&r));CHECK(pa_stream_is_corked(s)==1);
CHECK(!pa_stream_disconnect(s));pa_stream_unref(s);pa_context_disconnect(c);CHECK(pa_context_get_state(c)==PA_CONTEXT_TERMINATED);pa_context_unref(c);pa_threaded_mainloop_unlock(m);pa_threaded_mainloop_stop(m);pa_threaded_mainloop_free(m);puts("ALL OK");}
