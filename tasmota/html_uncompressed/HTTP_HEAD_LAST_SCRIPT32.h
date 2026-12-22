// Modified 2026-12 by Martin Hartenberger for WattVibe; changes are marked WattVibe, list: docs/architecture.md
const char HTTP_HEAD_LAST_SCRIPT32[] PROGMEM =
  "function jd(){"                        // Add label name='' based on provided id=''
    "var t=0,i=document.querySelectorAll('input,button,textarea,select');"
    "while(i.length>=t){"
      "if(i[t]){"
        "i[t]['name']=(i[t].hasAttribute('id')&&(!i[t].hasAttribute('name')))?i[t]['id']:i[t]['name'];"
      "}"
      "t++;"
    "}"
  "}"
  "function sf(s){"
    "var t=0,i=document.querySelectorAll('.hf');"
    "while(i.length>=t){"
      "if(i[t]){"
        "i[t].style.display=s?'block':'none';"
      "}"
      "t++;"
    "}"
  "}"
  "wl(jd);"                               // Add name='' to any id='' in input,button,textarea,select
  // experimental
  "function su(t){"
    // "console.log('su()');"
    "eb('f3').style.display='none';"
    "eb('f2').style.display='block';"
    "t.form.submit();"
  "}"
  "function upl(t){"                            // check file's first byte to decide next step
    "var sl=t.form['u2'].files[0].slice(0,1);"  // load only first byte of file
    // "console.log(sl);"
    // "console.log(sl.length);"
    "var rd=new FileReader();"
    "rd.onload=()=>{"
      // "console.log(\"rd.onload\");"
      "var bb=new Uint8Array(rd.result);"
      // "console.log(bb[0]);"
      // "console.log(bb.length);"
      "if(bb.length==1&&bb[0]==0xE9){"
        "fct(t);"            // upload via factory
      "}else{"
        "t.form.submit();"  // normal upload
      "};"
    "};"
    "rd.readAsArrayBuffer(sl);"
    "return false;"
  "};"

  "function fct(t){"
    "var x=new XMLHttpRequest();"
    "x.open('GET','/u4?u4=fct&api=',true);"
    "x.timeout=5000;"                               // WattVibe: an answer lost in the restart ends as status 0 (retry) instead of waiting forever
    "x.onreadystatechange=()=>{"
    //   "console.log('x.readyState=%%i x.status=%%i',x.readyState,x.status);"
      "if(x.readyState!=4)return;"
      "var s=(x.status==200)?x.responseText:'';"
      // "console.log('responseText:'+s);"
      "if(s=='true'||s=='none')setTimeout(()=>{su(t);},1000);"   // in safeboot (or no safeboot partition): upload now
      "else setTimeout(()=>{fct(t);},(s=='false')?6000:2000);"  // WattVibe: any other answer (error, page, no answer) is retried
    "};"
    "x.send();"
    // "console.log('after send');"
  "}"
  "</script>";
