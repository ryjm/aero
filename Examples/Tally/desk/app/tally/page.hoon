|=  count=@ud
^-  manx
;html(lang "en")
  ;head
    ;title:"Tally"
    ;meta(charset "utf-8");
    ;meta(name "viewport", content "width=device-width, initial-scale=1");
    ;style:'''
           :root { color-scheme: light dark; font: 100% system-ui; }
           body { margin: 0; display: grid; place-items: center; min-height: 100svh; }
           main { text-align: center; padding: 1rem; min-width: 0; }
           h1 { font-size: 1.25rem; }
           output { display: block; font-size: 5rem; font-weight: 600; margin: 1rem 0 2rem; overflow-wrap: anywhere; }
           button { background: #145aca; color: white; border: none; border-radius: .75rem;
                    font: 600 1.125rem system-ui; padding: .875rem 3rem; cursor: pointer; }
           button:hover { background: #104ba7; }
           button:active { background: #093778; }
           '''
  ==
  ;body
    ;main
      ;h1:"Tally"
      ;output:"{(a-co:co count)}"
      ;form(method "post", action "/apps/tally")
        ;button(type "submit"):"Add 1"
      ==
    ==
  ==
==
