// What the page does beyond being read: the copy buttons, the page in
// another of Nova's themes, and the small screen whose windows tile.

for (const button of document.querySelectorAll('.copy')) {
  button.hidden = false
  button.addEventListener('click', async () => {
    const code = button.parentElement.querySelector('code')
    try {
      await navigator.clipboard.writeText(code.textContent)
      button.textContent = 'Copied'
    } catch {
      // No leave to write there: selected, for the reader to copy.
      getSelection().selectAllChildren(code)
      button.textContent = 'Press Ctrl+C'
    }
    setTimeout(() => { button.textContent = 'Copy' }, 2000)
  })
}

const themes = document.querySelector('.themes')
if (themes) {
  themes.hidden = false
  const page = document.documentElement
  themes.addEventListener('click', event => {
    const picked = event.target.closest('button')
    if (!picked) return
    for (const button of themes.querySelectorAll('button')) button.setAttribute('aria-pressed', button === picked)
    for (const name of ['bg', 'fg', 'accent']) page.style.setProperty('--' + name, picked.style.getPropertyValue('--its-' + name))
    page.style.colorScheme = picked.dataset.mode
  })
}

const screen = document.querySelector('.screen')
const keys = document.querySelector('.keys')
let windows = [...screen.children]
let front = windows.at(-1)

// Every window that does not float takes half of what is left, across or
// down, whichever is longer, and the last takes the rest: as Hyprland does.
function arrange() {
  let [x, y, w, h] = [0, 0, 100, 100]
  const tiled = windows.filter(window => !window.classList.contains('floats'))
  const put = (window, ...at) => ['left', 'top', 'width', 'height'].forEach((side, i) => { window.style[side] = at[i] + '%' })
  tiled.forEach((window, i) => {
    if (i === tiled.length - 1) return put(window, x, y, w, h)
    if (w * 1.6 >= h) { w /= 2; put(window, x, y, w, h); x += w }
    else { h /= 2; put(window, x, y, w, h); y += h }
  })
  windows.forEach(window => window.classList.toggle('on', window === front))
  windows.filter(window => window.classList.contains('floats')).forEach((window, i) => put(window, 26 + 5 * i, 22 + 6 * i, 48, 52))
  keys.querySelector('[data-do=open]').disabled = windows.length >= 6
  for (const name of ['float', 'close']) keys.querySelector(`[data-do=${name}]`).disabled = windows.length === 0
}

const does = {
  open() {
    front = document.createElement('i')
    front.className = 'new'
    windows.push(front)
    screen.append(front)
    arrange()
    front.offsetWidth // drawn small once, to grow from there
    front.classList.remove('new')
  },
  float() {
    front.classList.toggle('floats')
    arrange()
  },
  close() {
    const gone = front
    windows = windows.filter(window => window !== gone)
    front = windows.at(-1)
    gone.classList.add('new')
    setTimeout(() => gone.remove(), 130)
    arrange()
  }
}

keys.hidden = false
keys.addEventListener('click', event => {
  const button = event.target.closest('button')
  if (button) does[button.dataset.do]()
})
screen.addEventListener('pointerdown', event => {
  if (!windows.includes(event.target)) return
  front = event.target
  arrange()
})
arrange()
