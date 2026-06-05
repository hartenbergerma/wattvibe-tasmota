#!/bin/bash
HOST=192.168.178.30

curl -s -F 'file=@autoexec.be'        "http://$HOST/ufsu" && echo "" && \
curl -s -F 'file=@wattvibe_light.be' "http://$HOST/ufsu" && echo "" && \
curl -s -F 'file=@wattvibe_ble.be'   "http://$HOST/ufsu" && echo "" && \
curl -s -F 'file=@wattvibe_web.be'   "http://$HOST/ufsu" && echo "" && \
curl -s -F 'file=@wattvibe.be'       "http://$HOST/ufsu" && echo "" && \
curl -G "http://$HOST/cm" --data-urlencode "cmnd=Restart 1" | cat
