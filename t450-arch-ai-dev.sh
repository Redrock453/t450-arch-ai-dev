#!/usr/bin/env bash
# ============================================================
#  T450 Arch Linux — AI-Dev Post-Install Script
#  Вячеслав / Redrock453
#  Tested: Arch rolling, Intel Broadwell, 16 GB RAM, no dGPU
# ============================================================
set -euo pipefail

# ── Кольори ──────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

info()    { echo -e "${CYAN}[•]${NC} $*"; }
ok()      { echo -e "${GREEN}[✓]${NC} $*"; }
warn()    { echo -e "${YELLOW}[!]${NC} $*"; }
section() { echo -e "\n${BOLD}${CYAN}══ $* ══${NC}\n"; }
die()     { echo -e "${RED}[✗]${NC} $*"; exit 1; }

# ── Перевірки ─────────────────────────────────────────────────
[[ $EUID -eq 0 ]] && die "Не запускай від root. Потрібен sudo у групі wheel."
command -v pacman &>/dev/null || die "Це не Arch Linux."

LOGFILE="$HOME/.ai-dev-install.log"
exec > >(tee -a "$LOGFILE") 2>&1
info "Лог: $LOGFILE"

# ── Конфіг (редагуй за потребою) ─────────────────────────────
AI_VENV="$HOME/.venvs/ai"
PROJECTS_DIR="$HOME/projects"
MODELS_DIR="$HOME/.local/share/models"
USE_SWAY=false          # true = Sway (Wayland), false = залишити поточний DE
INSTALL_OLLAMA=true
INSTALL_DOCKER=true
INSTALL_TAILSCALE=true
INSTALL_ZSH=true

# ─────────────────────────────────────────────────────────────
section "1 / Базове оновлення системи"
sudo pacman -Syu --noconfirm
ok "Система оновлена"

# ─────────────────────────────────────────────────────────────
section "2 / AUR-хелпер (yay)"
if ! command -v yay &>/dev/null; then
  info "Встановлюю yay..."
  sudo pacman -S --noconfirm --needed git base-devel
  tmp=$(mktemp -d)
  git clone https://aur.archlinux.org/yay.git "$tmp/yay"
  (cd "$tmp/yay" && makepkg -si --noconfirm)
  rm -rf "$tmp"
  ok "yay встановлено"
else
  ok "yay вже є"
fi

# ─────────────────────────────────────────────────────────────
section "3 / ThinkPad T450 — залізна оптимізація"
sudo pacman -S --noconfirm --needed \
  intel-ucode thermald tlp tlp-rdw \
  acpi_call powertop \
  libva-intel-driver intel-media-driver \
  xf86-video-intel mesa

# TLP — основа енергозбереження
sudo systemctl enable --now tlp
sudo systemctl enable --now thermald

# Trackpoint + тачпад налаштування
sudo tee /etc/udev/rules.d/10-trackpoint.rules > /dev/null <<'UDEV'
ACTION=="add", SUBSYSTEM=="input", ATTR{name}=="TPPS/2 IBM TrackPoint", \
  ATTR{device/sensitivity}="200", ATTR{device/speed}="100"
UDEV

ok "ThinkPad оптимізовано"

# ─────────────────────────────────────────────────────────────
section "4 / Dev-інструменти"
sudo pacman -S --noconfirm --needed \
  git git-lfs neovim tmux btop htop \
  ripgrep fd bat fzf eza \
  wget curl unzip jq yq \
  openssh tailscale \
  python python-pip uv \
  nodejs npm go rust \
  cmake ninja gcc clang \
  docker docker-compose \
  github-cli

yay -S --noconfirm --needed \
  lazygit lazydocker \
  git-delta \
  python-poetry \
  nvim-lazy 2>/dev/null || true

# thinkfan з AUR (для T450)
yay -S --noconfirm --needed thinkfan 2>/dev/null || true
if command -v thinkfan &>/dev/null && [[ ! -f /etc/thinkfan.yaml ]]; then
  sudo tee /etc/thinkfan.yaml > /dev/null <<'THINKFANYAML'
sensors:
  - tpacpi: /proc/acpi/ibm/thermal
    indices: [1, 2, 3, 4, 5, 6, 7, 8]

fans:
  - tpacpi: /proc/acpi/ibm/fan

levels:
  - [0, 0, 60]
  - [1, 55, 65]
  - [2, 60, 70]
  - [3, 65, 75]
  - [4, 70, 80]
  - [5, 75, 85]
  - [7, 80, 32767]
THINKFANYAML
  sudo systemctl enable --now thinkfan
fi

ok "Dev-інструменти встановлено"

# ─────────────────────────────────────────────────────────────
section "5 / Python AI-стек (CPU-оптимізовано)"
info "Створюю venv: $AI_VENV"
mkdir -p "$(dirname "$AI_VENV")"
uv venv "$AI_VENV"

# shellcheck disable=SC1090
source "$AI_VENV/bin/activate"

info "Встановлюю PyTorch CPU..."
uv pip install torch torchvision torchaudio \
  --index-url https://download.pytorch.org/whl/cpu

info "Встановлюю AI/ML бібліотеки..."
uv pip install \
  transformers datasets accelerate \
  sentence-transformers \
  onnxruntime \
  openai anthropic groq \
  langchain langchain-community langchain-openai \
  qdrant-client \
  fastapi uvicorn[standard] pydantic \
  httpx aiohttp websockets \
  python-telegram-bot \
  whisper openai-whisper \
  pillow opencv-python-headless \
  numpy pandas scipy matplotlib \
  jupyter jupyterlab ipywidgets \
  python-dotenv rich typer \
  pytest pytest-asyncio black ruff mypy

info "Встановлюю llama-cpp-python з AVX2..."
CMAKE_ARGS="-DLLAMA_AVX2=ON -DLLAMA_F16C=ON -DLLAMA_FMA=ON" \
  uv pip install llama-cpp-python --no-binary llama-cpp-python

deactivate
ok "Python AI-стек готовий: $AI_VENV"

# ─────────────────────────────────────────────────────────────
section "6 / Ollama"
if $INSTALL_OLLAMA; then
  if ! command -v ollama &>/dev/null; then
    info "Встановлюю Ollama..."
    curl -fsSL https://ollama.com/install.sh | sh
  fi
  sudo systemctl enable --now ollama

  info "Завантажую базові моделі (CPU-friendly)..."
  # Qwen2.5 3B — легкий, швидкий, українська є
  ollama pull qwen2.5:3b &
  # Nomic embeddings для RAG
  ollama pull nomic-embed-text &
  wait
  ok "Ollama + моделі готові"
fi

# ─────────────────────────────────────────────────────────────
section "7 / Docker"
if $INSTALL_DOCKER; then
  sudo systemctl enable --now docker
  sudo usermod -aG docker "$USER"

  info "Запускаю Qdrant (RAG-backend)..."
  mkdir -p "$HOME/.local/share/qdrant/storage"
  docker run -d \
    --name qdrant \
    --restart unless-stopped \
    -p 6333:6333 -p 6334:6334 \
    -v "$HOME/.local/share/qdrant/storage:/qdrant/storage" \
    qdrant/qdrant:latest 2>/dev/null || \
    warn "Qdrant вже запущено або помилка Docker (перелогінься для групи docker)"

  ok "Docker + Qdrant готові"
fi

# ─────────────────────────────────────────────────────────────
section "8 / Tailscale"
if $INSTALL_TAILSCALE; then
  sudo systemctl enable --now tailscaled
  info "Tailscale запущено. Авторизуй вручну:"
  echo -e "  ${YELLOW}sudo tailscale up${NC}"
  ok "Tailscale daemon активний"
fi

# ─────────────────────────────────────────────────────────────
section "9 / ZSH + Starship"
if $INSTALL_ZSH; then
  sudo pacman -S --noconfirm --needed zsh zsh-completions zsh-autosuggestions zsh-syntax-highlighting

  if ! command -v starship &>/dev/null; then
    curl -sS https://starship.rs/install.sh | sh -s -- --yes
  fi

  if [[ "$SHELL" != "$(which zsh)" ]]; then
    sudo chsh -s "$(which zsh)" "$USER"
    info "Shell змінено на zsh (потрібен перелогін)"
  fi

  # .zshrc якщо нема
  if [[ ! -f "$HOME/.zshrc" ]]; then
    cat > "$HOME/.zshrc" <<'ZSHRC'
# ── Starship ─────────────────────────────────────
eval "$(starship init zsh)"

# ── Plugins ──────────────────────────────────────
source /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh
source /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh

# ── AI venv alias ────────────────────────────────
alias ai="source $HOME/.venvs/ai/bin/activate"
alias dv="deactivate"

# ── Зручності ────────────────────────────────────
alias ls='eza --icons'
alias ll='eza -lah --icons'
alias cat='bat'
alias grep='rg'
alias find='fd'
alias lg='lazygit'
alias ld='lazydocker'

# ── Tailscale ────────────────────────────────────
alias ts='sudo tailscale'
alias tss='sudo tailscale status'

# ── Docker ───────────────────────────────────────
alias dc='docker compose'
alias dps='docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"'

# ── Ollama ───────────────────────────────────────
alias olls='ollama list'
alias ollr='ollama run'

# ── Projects ─────────────────────────────────────
export PROJECTS="$HOME/projects"
export AI_VENV="$HOME/.venvs/ai"
export MODELS_DIR="$HOME/.local/share/models"

# PATH
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
ZSHRC
  fi
  ok "ZSH + Starship готові"
fi

# ─────────────────────────────────────────────────────────────
section "10 / Структура проєктів"
mkdir -p \
  "$PROJECTS_DIR"/{vika_ok,grim-fpv-ai,spiderlink,sandbox} \
  "$MODELS_DIR" \
  "$HOME/.config/nvim" \
  "$HOME/.local/bin"

ok "Структура папок створена"

# ─────────────────────────────────────────────────────────────
section "11 / Sway (опційно)"
if $USE_SWAY; then
  sudo pacman -S --noconfirm --needed \
    sway swaybar swaybg swayidle swaylock \
    waybar wofi alacritty mako \
    xdg-desktop-portal-wlr wl-clipboard \
    grim slurp
  ok "Sway встановлено"
fi

# ─────────────────────────────────────────────────────────────
section "12 / Kernel параметри (T450 CPU boost)"
GRUB_PARAMS="quiet loglevel=3 intel_idle.max_cstate=1 processor.max_cstate=1 mitigations=off"
if grep -q "GRUB_CMDLINE_LINUX_DEFAULT" /etc/default/grub; then
  sudo sed -i "s|GRUB_CMDLINE_LINUX_DEFAULT=.*|GRUB_CMDLINE_LINUX_DEFAULT=\"$GRUB_PARAMS\"|" \
    /etc/default/grub
  sudo grub-mkconfig -o /boot/grub/grub.cfg
  ok "GRUB оновлено (intel C-state оптимізація для inference)"
fi

# ─────────────────────────────────────────────────────────────
section "✅ Встановлення завершено"
echo -e "
${BOLD}Що встановлено:${NC}
  ${GREEN}✓${NC} TLP + Thinkfan + Intel оптимізація
  ${GREEN}✓${NC} Python AI venv: ${CYAN}$AI_VENV${NC}
  ${GREEN}✓${NC} PyTorch CPU + llama-cpp (AVX2) + transformers
  ${GREEN}✓${NC} Ollama (qwen2.5:3b, nomic-embed-text)
  ${GREEN}✓${NC} Docker + Qdrant (localhost:6333)
  ${GREEN}✓${NC} Tailscale daemon
  ${GREEN}✓${NC} ZSH + Starship + dev-aliases
  ${GREEN}✓${NC} Neovim + lazygit + lazydocker

${BOLD}Наступні кроки:${NC}
  1. ${YELLOW}sudo tailscale up${NC}               — підключись до своєї мережі
  2. ${YELLOW}source ~/.zshrc${NC}                 — або перелогінься
  3. ${YELLOW}ai${NC}                              — активація AI venv
  4. ${YELLOW}ollama run qwen2.5:3b${NC}           — тест локального LLM
  5. ${YELLOW}curl localhost:6333/health${NC}       — перевір Qdrant

${BOLD}Твої VPS в Tailscale:${NC}
  DO vika-do-v2:  ${CYAN}100.68.33.14${NC}  (Qdrant :6333)
  LightNode VPS:  ${CYAN}100.120.118.102${NC}

${YELLOW}⚠ Перезавантаж систему для застосування всіх змін${NC}
"