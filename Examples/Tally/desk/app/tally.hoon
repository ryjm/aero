/+  default-agent, *server
/=  page  /app/tally/page
/*  manifest  %json  /aero/json
=*  card  card:agent:gall
=|  count=@ud
^-  agent:gall
|_  =bowl:gall
+*  this   .
    def    ~(. (default-agent this %|) bowl)
    value  [%json !>((numb:enjs:format count))]
++  on-init
  ^-  (quip card _this)
  :_  this
  [%pass /bind %arvo %e %connect [~ /apps/tally] dap.bowl]~
++  on-save  !>(count)
++  on-load
  |=  old=vase
  `this(count !<(@ud old))
::
++  on-peek
  |=  =path
  ^-  (unit (unit cage))
  ?.  =(/x/count path)  [~ ~]
  ``value
++  on-watch
  |=  =path
  ^-  (quip card _this)
  ?:  ?=([%http-response @ ~] path)  `this
  ?>  =(our.bowl src.bowl)
  ?.  =(/count path)  (on-watch:def path)
  [[%give %fact ~ value]~ this]
++  on-poke
  |=  [=mark =vase]
  |^  ^-  (quip card _this)
  ?:  =(%handle-http-request mark)
    (serve !<([@ta inbound-request:eyre] vase))
  ?>  =(our.bowl src.bowl)
  ?.  =(%json mark)  (on-poke:def mark vase)
  ?>  =([%s 'increment'] !<(json vase))
  (increment ~)
  ++  increment
    |=  replies=(list card)
    ^-  (quip card _this)
    =.  count  +(count)
    [[[%give %fact ~[/count] value] replies] this]
  ::
  ++  serve
    |=  [id=@ta req=inbound-request:eyre]
    ^-  (quip card _this)
    =*  r  request.req
    =/  reply  (cury give-simple-payload:app id)
    ?.  &(authenticated.req =(src.bowl our.bowl))
      [(reply (login-redirect:gen r)) this]
    ?:  =(method.r %'GET')
      :_  this
      %-  reply
      ?+  url.r  not-found:gen
        %'/apps/tally/aero.json'  (json-response:gen manifest)
        ?(%'/apps/tally' %'/apps/tally/')  (manx-response:gen (page count))
      ==
    ?.  &(=(method.r %'POST') =(url.r '/apps/tally'))
      [(reply not-found:gen) this]
    ?~  (find ~[['sec-fetch-site' 'same-origin']] header-list.r)
      [(reply [[403 ~] ~]) this]
    (increment (reply [[303 ['location' '/apps/tally']~] ~]))
  --
++  on-arvo
  |=  [=wire sign=sign-arvo]
  ^-  (quip card _this)
  ?.  =(/bind wire)  (on-arvo:def wire sign)
  ?>  ?=([%eyre %bound *] sign)
  ?>  accepted.sign
  `this
++  on-agent  on-agent:def
++  on-leave  on-leave:def
++  on-fail   on-fail:def
--
