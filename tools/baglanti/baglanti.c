// Bir yandan bağlantı kurup kapatır, bir yandan bağlantı listesini sorar (Steam açılırken olan da budur).
// Wine 11.16'nın wineserver'ı düzeltilmemişse 1-2 saniyede kapanır (Wine.swift, fixServer). 8 saniye sonra 0 ile biter.
typedef unsigned long long u64; typedef unsigned int u32; typedef unsigned short u16; typedef void *P;
#define I __declspec(dllimport)
I P LoadLibraryA(const char*); I P GetProcAddress(P,const char*); I void ExitProcess(u32); I u32 GetTickCount(void);
I P CreateThread(P,u64,P,P,u32,P); I P VirtualAlloc(P,u64,u32,u32); I P GetStdHandle(u32); I int WriteFile(P,const void*,u32,u32*,P);
struct sa{u16 f,p;u32 a;char z[8];};
static P (*sock)(int,int,int); static int (*con)(P,struct sa*,int),(*ioc)(P,u32,u32*),(*cls)(P); static P (*acc)(P,P,P);
static u32 (*tab)(P,u32*,int,u32,int,u32); static struct sa *pad;
#define ad (*pad)
 static P ls; static volatile u32 yeni,soru,hata;
static u32 baglan(P x){ for(;;){ P s=sock(2,1,0); u32 on=1; ioc(s,0x8004667e,&on); con(s,&ad,16); P c=acc(ls,0,0); yeni++; cls(s); cls(c);} }
static char *buf[2];
static u32 sor(P x){ for(;;){ u32 n=65536; if(tab(buf[(u64)x],&n,0,2,4,0)) hata++; soru++; } }
static void yaz(const char*m,u32 v){ char t[64]; int i=0; while(m[i]){t[i]=m[i];i++;} char d[12]; int k=0; do{d[k++]='0'+v%10;v/=10;}while(v); while(k)t[i++]=d[--k]; t[i++]='\n'; u32 w; WriteFile(GetStdHandle(-11),t,i,&w,0);}
void start(void){
  pad=VirtualAlloc(0,4096,0x3000,4);buf[0]=VirtualAlloc(0,65536,0x3000,4);buf[1]=VirtualAlloc(0,65536,0x3000,4);
  P w=LoadLibraryA("ws2_32.dll"),ip=LoadLibraryA("iphlpapi.dll"); static char wd[1024];
  ((int(*)(int,P))GetProcAddress(w,"WSAStartup"))(0x202,wd);
  sock=GetProcAddress(w,"socket");con=GetProcAddress(w,"connect");ioc=GetProcAddress(w,"ioctlsocket");cls=GetProcAddress(w,"closesocket");acc=GetProcAddress(w,"accept");
  tab=GetProcAddress(ip,"GetExtendedTcpTable");
  int (*bnd)(P,struct sa*,int)=GetProcAddress(w,"bind"),(*lis)(P,int)=GetProcAddress(w,"listen"),(*nam)(P,struct sa*,int*)=GetProcAddress(w,"getsockname");
  ls=sock(2,1,0); ad.f=2; ad.a=0x0100007f; int l=16; bnd(ls,&ad,16); lis(ls,100); nam(ls,&ad,&l);
  for(int i=0;i<60;i++){P s=sock(2,1,0);con(s,&ad,16);acc(ls,0,0);}
  yaz("hazir ",60); CreateThread(0,0,sor,(P)0,0,0);CreateThread(0,0,sor,(P)1,0,0);CreateThread(0,0,baglan,0,0,0);
  u32 t=GetTickCount(),son=t; while(GetTickCount()-t<8000) if(GetTickCount()-son>2000){son=GetTickCount();yaz("soru ",soru);yaz("yeni ",yeni);}
  yaz("BITTI soru ",soru); yaz("hata ",hata); ExitProcess(0);
}
