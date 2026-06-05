#!/bin/bash
HOST=192.168.178.30

curl -s -F 'file=@autoexec.be'        "http://$HOST/ufsu" && echo "" && \
curl -s -F 'file=@wattvibe_light.be' "http://$HOST/ufsu" && echo "" && \
curl -s -F 'file=@wattvibe_ble.be'   "http://$HOST/ufsu" && echo "" && \
curl -s -F 'file=@wattvibe_web.be'   "http://$HOST/ufsu" && echo "" && \
curl -s -F 'file=@wattvibe.be'       "http://$HOST/ufsu" && echo "" && \
curl -s -G "http://$HOST/cm" \
  --data-urlencode "cmnd=br if wattvibe_driver!=nil;tasmota.remove_driver(wattvibe_driver);end;load('wattvibe_light.be');load('wattvibe_ble.be');load('wattvibe_web.be');load('wattvibe.be')" \
| cat
