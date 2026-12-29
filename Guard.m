#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <poll.h>
#include <unistd.h>
#include <fcntl.h>
#include <time.h>
#ifndef MOCK
#define SOCK "/var/run/local.awakedots.StayAwake.sock"
#define MARK "/var/run/local.awakedots.StayAwake.active"
static int state(void) {
 FILE *p=popen("/usr/sbin/ioreg -r -c IOPMrootDomain -d 1 | /usr/bin/awk '$1==\"\\\"SleepDisabled\\\"\" {print $3}'","r");
 if(!p) return -1;
 char b[16]={0}; fgets(b,sizeof b,p); pclose(p);
 return !strcmp(b,"Yes\n")?1:!strcmp(b,"No\n")?0:-1;
}
static void change(int on) { system(on?"/usr/bin/pmset -a disablesleep 1":"/usr/bin/pmset -a disablesleep 0"); }
#else
#define SOCK "./mock.sock"
#define MARK "./mock.active"
static int value;
static int state(void){return value;}
static void change(int on){value=on;}
#endif
static volatile sig_atomic_t done;
static void stop(int sig){done=1;}
static BOOL trusted(int fd) {
 uid_t u; gid_t g;
 if(getpeereid(fd,&u,&g)||u!=OWNER) return NO;
 audit_token_t token; socklen_t n=sizeof token;
 if(getsockopt(fd,SOL_LOCAL,LOCAL_PEERTOKEN,&token,&n)||n!=sizeof token) return NO;
 NSDictionary *attrs=@{(__bridge NSString *)kSecGuestAttributeAudit:[NSData dataWithBytes:&token length:n]};
 SecCodeRef guest=NULL;
 if(SecCodeCopyGuestWithAttributes(NULL,(__bridge CFDictionaryRef)attrs,0,&guest)) return NO;
 SecRequirementRef req=NULL;
 BOOL ok=SecRequirementCreateWithString(CFSTR("cdhash H\"" HASH "\""),0,&req)==0 && SecCodeCheckValidity(guest,0,req)==0;
 if(req) CFRelease(req);
 CFRelease(guest); return ok;
}
static void restore(void){
 if(access(MARK,F_OK)) return;
 for(int i=0;i<3;i++){
   if(state()!=0) change(0);
   if(state()==0){unlink(MARK);return;}
   sleep(1);
 }
 exit(2);
}
static void serve(int fd){
 struct pollfd p={fd,POLLIN,0};
 char request;
 if(!trusted(fd)||poll(&p,1,2000)<=0||read(fd,&request,1)!=1||request!='1'||state()!=0||done)return;
 int m=open(MARK,O_CREAT|O_EXCL|O_WRONLY,0600);
 if(m<0)return;
 close(m);
 change(1);
 if(state()==1&&write(fd,"Y",1)==1){
   while(!done && poll(&p,1,3000)==0 && state()==1){}
 }
 restore();
}
int main(void){
#ifndef MOCK
 if(geteuid()!=0)return 1;
#endif
 signal(SIGPIPE,SIG_IGN); signal(SIGTERM,stop); signal(SIGINT,stop);
 restore();
 int s=socket(AF_UNIX,SOCK_STREAM,0);
 struct sockaddr_un a={.sun_family=AF_UNIX,.sun_path=SOCK};
 unlink(SOCK); umask(077);
 if(s<0||bind(s,(void*)&a,sizeof a)||chown(SOCK,OWNER,-1)||chmod(SOCK,0600)||listen(s,4))return 1;
 fcntl(s,F_SETFD,FD_CLOEXEC);
 struct pollfd p={s,POLLIN,0};
 while(!done) @autoreleasepool {
   if(poll(&p,1,1000)<=0) continue;
   int fd=accept(s,NULL,NULL);
   if(fd>=0){fcntl(fd,F_SETFD,FD_CLOEXEC);serve(fd);close(fd);}
 }
 unlink(SOCK);
}
