// Oyun videosu denemesi, Unreal gibi: çözücüyü bul, "D3D11 biliyor musun?" diye sor, biliyorsa ekran kartını ver, kareleri çöz.
#include <windows.h>
#include <initguid.h>
#include <d3d11.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mftransform.h>
#include <mferror.h>
#include <cstdio>
#define C(x) do{HRESULT h=x;if(FAILED(h)){printf("HATA %s 0x%08lx\n",#x,h);return 1;}}while(0)
static DWORD WINAPI dog(void*){Sleep(20000);puts("ZAMAN ASIMI");fflush(stdout);ExitProcess(9);}
// Kullanım: video64.exe <ornek.ham>  (kare başına 4 bayt uzunluk + ham H.264; 60 kare, 320x240)
int main(int argc,char**argv){if(argc<2)return 1;setvbuf(stdout,0,_IONBF,0);CreateThread(0,0,dog,0,0,0);CoInitializeEx(0,COINIT_MULTITHREADED);C(MFStartup(MF_VERSION,0));
 IMFMediaType*in;MFCreateMediaType(&in);in->SetGUID(MF_MT_MAJOR_TYPE,MFMediaType_Video);in->SetGUID(MF_MT_SUBTYPE,MFVideoFormat_H264);MFSetAttributeSize(in,MF_MT_FRAME_SIZE,320,240);MFSetAttributeRatio(in,MF_MT_FRAME_RATE,30,1);
 FILE*fp=fopen(argv[1],"rb");if(!fp)return 1;
 MFT_REGISTER_TYPE_INFO ti={MFMediaType_Video,MFVideoFormat_H264};IMFActivate**ac;UINT32 n=0;C(MFTEnumEx(MFT_CATEGORY_VIDEO_DECODER,MFT_ENUM_FLAG_ALL,&ti,0,&ac,&n));if(!n){puts("cozucu yok");return 1;}
 IMFTransform*t=0;GUID sg;in->GetGUID(MF_MT_SUBTYPE,&sg);printf("tur %.4s, %u cozucu; ",(char*)&sg.Data1,n);
 if(sg!=MFVideoFormat_H264){in->SetGUID(MF_MT_SUBTYPE,MFVideoFormat_H264);}
 for(UINT32 q=0;q<n;q++){IMFTransform*c=0;if(FAILED(ac[q]->ActivateObject(IID_PPV_ARGS(&c))))continue;HRESULT h=c->SetInputType(0,in,MFT_SET_TYPE_TEST_ONLY);HRESULT h2=c->SetInputType(0,in,0);printf("[%u: %08lx %08lx] ",q,h,h2);if(SUCCEEDED(h2)){t=c;break;}}
 if(!t){puts("kabul eden yok");return 1;}IMFAttributes*a;UINT32 aware=0;if(SUCCEEDED(t->GetAttributes(&a)))a->GetUINT32(MF_SA_D3D11_AWARE,&aware);
 if(aware){ID3D11Device*d;C(D3D11CreateDevice(0,D3D_DRIVER_TYPE_HARDWARE,0,D3D11_CREATE_DEVICE_VIDEO_SUPPORT|D3D11_CREATE_DEVICE_BGRA_SUPPORT,0,0,7,&d,0,0));UINT k;IMFDXGIDeviceManager*g;C(MFCreateDXGIDeviceManager(&k,&g));C(g->ResetDevice(d,k));C(t->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER,(ULONG_PTR)g));}
 C(t->SetInputType(0,in,0));auto setout=[&]{for(int i=0;;i++){IMFMediaType*o;HRESULT h=t->GetOutputAvailableType(0,i,&o);if(FAILED(h))return h;GUID s;o->GetGUID(MF_MT_SUBTYPE,&s);if(s==MFVideoFormat_NV12)return t->SetOutputType(0,o,0);}};C(setout());
 t->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING,0);t->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM,0);
 int out=0,px=-1;HRESULT bad=0;auto drain=[&]{for(;;){MFT_OUTPUT_STREAM_INFO si;t->GetOutputStreamInfo(0,&si);MFT_OUTPUT_DATA_BUFFER b={};if(!(si.dwFlags&MFT_OUTPUT_STREAM_PROVIDES_SAMPLES)){IMFMediaBuffer*m;MFCreateMemoryBuffer(si.cbSize,&m);MFCreateSample(&b.pSample);b.pSample->AddBuffer(m);m->Release();}DWORD s;HRESULT h=t->ProcessOutput(0,1,&b,&s);if(h==MF_E_TRANSFORM_STREAM_CHANGE){if(FAILED(setout()))return;continue;}if(FAILED(h)){if(h!=MF_E_TRANSFORM_NEED_MORE_INPUT)bad=h;return;}out++;if(out==30){IMFMediaBuffer*m;b.pSample->ConvertToContiguousBuffer(&m);BYTE*p;DWORD l;if(SUCCEEDED(m->Lock(&p,0,&l)))px=p[l/3];}b.pSample->Release();}};
 UINT32 z;for(LONGLONG ts=0;!bad&&fread(&z,4,1,fp)==1;ts+=333333){IMFMediaBuffer*m;MFCreateMemoryBuffer(z,&m);BYTE*p;m->Lock(&p,0,0);fread(p,1,z,fp);m->Unlock();m->SetCurrentLength(z);IMFSample*q;MFCreateSample(&q);q->AddBuffer(m);m->Release();q->SetSampleTime(ts);q->SetSampleDuration(333333);
  while(t->ProcessInput(0,q,0)==MF_E_NOTACCEPTING&&!bad)drain();q->Release();drain();}
 t->ProcessMessage(MFT_MESSAGE_COMMAND_DRAIN,0);if(!bad)drain();printf("d3d11 sozu %u, kare %d, parlaklik %d, hata 0x%08lx: %s\n",aware,out,px,bad,out==60&&px>60?"TAMAM":"BOZUK");return out==60?0:2;}
